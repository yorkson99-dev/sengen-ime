#!/usr/bin/env python3
"""Import only the two owner-approved, byte-identical S9-UI WebP assets."""
import argparse
import hashlib
from pathlib import Path
import stat
import zipfile

ASSETS = {
    "Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Resources/YukibaBrand.webp":
        (44878, "568c518ac0682ed00b65a2da0c5838b003cbd21a2e69050d7f3545efd72f91f7"),
    "Scripts/Resources/SengenSetupBackground.webp":
        (193166, "e2f7b95fc2b117504a0f745b3349ffc3ae5f85b2c2e77baa3bdec29bd47793fd"),
}

def verify(name, data):
    size, digest = ASSETS[name]
    if len(data) != size or hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("incorrect approved asset: " + name)

def target(root, name):
    path = root
    for part in Path(name).parts:
        path = path / part
        if path.is_symlink():
            raise ValueError("refusing symlink: " + str(path))
    return path

def read_archive(archive):
    with zipfile.ZipFile(archive) as z:
        entries = z.infolist()
        if len(entries) != len(ASSETS) or {e.filename for e in entries} != set(ASSETS):
            raise ValueError("ZIP must contain exactly the two approved paths")
        data = {}
        for e in entries:
            if e.is_dir() or stat.S_ISLNK(e.external_attr >> 16) or e.file_size != ASSETS[e.filename][0]:
                raise ValueError("invalid archive entry: " + e.filename)
            data[e.filename] = z.read(e)
            verify(e.filename, data[e.filename])
        return data

def run(root, archive=None, scope="all"):
    root = Path(root).resolve(strict=True)
    if not (root / "Release-Version.plist").is_file():
        raise ValueError("not a Sengen checkout")
    if archive is not None:
        data = read_archive(archive)
        paths = {name: target(root, name) for name in data}
        # Validate both destinations before writing. Never overwrite existing bytes.
        for name, path in paths.items():
            if path.exists():
                if not path.is_file():
                    raise ValueError("not a regular file: " + str(path))
                verify(name, path.read_bytes())
            for parent in path.parents:
                if parent.exists() and not parent.is_dir():
                    raise ValueError("invalid destination parent: " + str(parent))
        for name, path in paths.items():
            if not path.exists():
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("xb") as stream:
                    stream.write(data[name])
    names = ASSETS if scope == "all" else [next(iter(ASSETS))]
    for name in names:
        path = target(root, name)
        if not path.is_file():
            raise ValueError("missing approved asset: " + name)
        verify(name, path.read_bytes())
    return len(names)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", nargs="?", type=Path)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--scope", choices=["app", "all"], default="all")
    args = parser.parse_args()
    try:
        count = run(args.root, args.archive, args.scope)
    except (OSError, ValueError, zipfile.BadZipFile, RuntimeError) as exc:
        parser.exit(1, str(exc) + "\n")
    print(f"Verified {count} approved S9-UI asset(s).")

if __name__ == "__main__":
    main()
