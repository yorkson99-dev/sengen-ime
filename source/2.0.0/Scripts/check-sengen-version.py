#!/usr/bin/env python3
"""川源功能版號只從 Release-Version.plist 讀取，遵守 SemVer 與 beta 序列格式。"""
from __future__ import annotations

import argparse
import plistlib
import re
import sys
from pathlib import Path

VERSION = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-(?:beta|rc)\.([1-9]\d*))?$")


def inspect(path: Path) -> tuple[str, str]:
    with path.open("rb") as file:
        record = plistlib.load(file)
    version = record.get("CFBundleShortVersionString")
    build = record.get("CFBundleVersion")
    if not isinstance(version, str) or VERSION.fullmatch(version) is None:
        raise ValueError("functional version must be MAJOR.MINOR.PATCH[-beta.N|-rc.N] (N starts at 1)")
    if isinstance(build, int):
        build = str(build)
    if not isinstance(build, str) or not re.fullmatch(r"[1-9]\d*", build):
        raise ValueError("build number must be a positive integer, independent from the functional version")
    return version, build


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plist", type=Path, default=Path("Release-Version.plist"))
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--require-beta", action="store_true")
    modes.add_argument("--require-rc", action="store_true")
    modes.add_argument("--require-final", action="store_true", help="Require stable version and no diagnostic channel")
    parser.add_argument("--channel")
    args = parser.parse_args()
    try:
        version, build = inspect(args.plist)
        if args.require_beta and "-beta." not in version:
            raise ValueError("research/diagnostic package requires beta.N")
        if args.require_rc and "-rc." not in version:
            raise ValueError("private RC requires rc.N")
        if args.require_final:
            if "-" in version:
                raise ValueError("final product requires MAJOR.MINOR.PATCH")
            with args.plist.open("rb") as file:
                if "SengenBuildChannel" in plistlib.load(file):
                    raise ValueError("final product must not carry a research/private RC channel")
        if args.channel is not None:
            with args.plist.open("rb") as file:
                if plistlib.load(file).get("SengenBuildChannel") != args.channel:
                    raise ValueError("built bundle channel differs from requested lane")
    except (OSError, ValueError, plistlib.InvalidFileException) as exc:
        print(f"VERSION INVALID: {exc}", file=sys.stderr)
        return 1
    print(f"川源輸入法 v{version} · 組建 {build}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
