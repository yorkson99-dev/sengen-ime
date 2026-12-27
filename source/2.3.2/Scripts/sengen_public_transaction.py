"""Atomic no-replace rename for public release output."""
import ctypes
import os
import sys


def exclusive_rename(source, dest):
    """Atomic no-replace rename; never fall back to a clobbering rename."""
    libc = ctypes.CDLL(None, use_errno=True)
    if sys.platform == "darwin":
        fn = libc.renamex_np
        fn.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
        args = (os.fsencode(source), os.fsencode(dest), 4)  # RENAME_EXCL
    elif sys.platform.startswith("linux"):
        fn = libc.renameat2
        fn.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
        args = (-100, os.fsencode(source), -100, os.fsencode(dest), 1)  # AT_FDCWD, RENAME_NOREPLACE
    else:
        raise ValueError("atomic no-replace rename unavailable")
    fn.restype = ctypes.c_int
    if fn(*args):
        err = ctypes.get_errno()
        raise OSError(err, os.strerror(err))

