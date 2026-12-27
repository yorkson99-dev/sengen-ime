#!/usr/bin/env python3
"""川源功能版號只從 Release-Version.plist 讀取，遵守 SemVer 與 beta 序列格式。"""
from __future__ import annotations

import argparse
import json
import plistlib
import re
import sys
from pathlib import Path

VERSION = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-(?:beta|rc)\.([1-9]\d*))?$")


MODULE_IDS = {"yukiba", "chihane", "personalization", "functional", "interface", "setup"}
MODULE_SCHEMA = "sengen.modules.v1"

# Build 67 was already delivered as the private T2-Beta.34 test ZIP.
# A stale receipt must not lower this verified historical floor.
PUBLIC_23_KNOWN_USED_BUILD = 67
MODULE_VERSION = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate module manifest field: {key}")
        result[key] = value
    return result


def read_module_versions(path: Path) -> dict:
    if not path.is_file() or path.is_symlink() or path.stat().st_size > 16384:
        raise ValueError("ModuleVersions.json is missing, linked or too large")
    data = path.read_bytes()
    if len(data) > 16384:
        raise ValueError("ModuleVersions.json exceeds size limit")
    root = json.loads(data, object_pairs_hook=unique_object)
    if (not isinstance(root, dict) or set(root) != {"schema", "modules"}
            or root["schema"] != MODULE_SCHEMA
            or not isinstance(root["modules"], dict) or not MODULE_IDS.issubset(root["modules"])):
        raise ValueError("Invalid module version manifest schema or module set")
    for name, entry in root["modules"].items():
        if name not in MODULE_IDS and not re.fullmatch(r"ext-[a-z][a-z0-9]*(?:-[a-z0-9]+)*", name):
            raise ValueError(f"Invalid extension module ID: {name}")
        if (not isinstance(entry, dict) or set(entry) != {"version", "contract"}
                or not isinstance(entry["version"], str)
                or MODULE_VERSION.fullmatch(entry["version"]) is None
                or not isinstance(entry["contract"], str)
                or re.fullmatch(r"[1-9][0-9]*", entry["contract"]) is None):
            raise ValueError(f"Invalid module version/contract: {name}")
    return root


def verify_module_versions(metadata: dict, manifest_path: Path) -> None:
    if metadata.get("SengenModuleVersions") != read_module_versions(manifest_path):
        raise ValueError("Packaged module versions differ from ModuleVersions.json")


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
    modes.add_argument("--require-stg-current", action="store_true")
    modes.add_argument("--require-beta", action="store_true")
    modes.add_argument("--require-rc", action="store_true")
    modes.add_argument("--require-final", action="store_true", help="Require stable version and no diagnostic channel")
    modes.add_argument("--require-t0", action="store_true")
    modes.add_argument("--require-t0m", action="store_true")
    modes.add_argument("--require-t1", action="store_true")
    modes.add_argument("--require-t2", action="store_true")
    modes.add_argument("--require-public-21", action="store_true")
    modes.add_argument("--require-public-23", action="store_true", help="Validate stable 2.3.0 metadata; does not authorize release")
    parser.add_argument("--after-build", help="Highest verified previously used build for public 2.3.0")
    parser.add_argument("--channel")
    parser.add_argument("--verify-module-versions", action="store_true", help="Require the packaged App/Setup module manifest to match the repository source")
    parser.add_argument("--require-r6-delivery", action="store_true", help="Prevent reuse of the already delivered T1 Beta.2/Build 21")
    args = parser.parse_args()
    if args.after_build is not None and not args.require_public_23:
        parser.error("--after-build requires --require-public-23")
    if args.require_public_23:
        if args.after_build is None or re.fullmatch(r"[1-9][0-9]*", args.after_build) is None:
            parser.error("--require-public-23 requires --after-build with the highest verified used build")
        if args.channel is not None:
            parser.error("Public 2.3.0 does not accept a private or research channel")
    try:
        version, build = inspect(args.plist)
        if args.require_beta and "-beta." not in version:
            raise ValueError("research/diagnostic package requires beta.N")
        if args.require_rc and "-rc." not in version:
            raise ValueError("private RC requires rc.N")
        with args.plist.open("rb") as file:
            metadata = plistlib.load(file)
        if args.verify_module_versions:
            verify_module_versions(metadata, Path(__file__).resolve().parents[1] / "ModuleVersions.json")
        stage = metadata.get("SengenStageVersion")
        if args.require_r6_delivery:
            if (not args.require_t1 or not isinstance(stage, str)
                    or not re.fullmatch(r"T1-Beta\.[1-9]\d*", stage)
                    or int(stage.rsplit(".", 1)[1]) < 3 or int(build) <= 21):
                raise ValueError("R6 delivery requires T1-Beta.3 or later and a new build above 21")
        if args.require_stg_current:
            if "-" in version or (stage is not None and (
                    not isinstance(stage, str) or not re.fullmatch(r"T[0-8](?:-[A-Z0-9]+)?-Beta\.[1-9]\d*", stage))):
                raise ValueError("current STG requires product version and valid optional stage metadata")
            expected = "yukiba-s9-stg" if args.channel else None
            if metadata.get("SengenBuildChannel") != expected:
                raise ValueError("current STG requires normal source metadata and fixed STG bundle channel")
        elif args.require_t0:
            if (stage, version) != ("T0-Beta.1", "2.0.0") or int(build) <= 15 or "SengenBuildChannel" in metadata:
                raise ValueError("T0 requires T0-Beta.1, 2.0.0, build above 15 and normal PROD metadata")
        elif args.require_t0m:
            if (version != "2.1.0" or not isinstance(stage, str)
                    or not re.fullmatch(r"T0-M-Beta\.[1-9]\d*", stage)
                    or int(build) <= 16 or "SengenBuildChannel" in metadata):
                raise ValueError("T0-M requires 2.1.0, T0-M-Beta.N, build above 16 and normal PROD metadata")
        elif args.require_t1:
            if (version != "2.2.0" or not isinstance(stage, str)
                    or not re.fullmatch(r"T1-Beta\.[1-9]\d*", stage)
                    or int(build) <= 18 or "SengenBuildChannel" in metadata):
                raise ValueError("T1 requires 2.2.0, T1-Beta.N, build above 18 and normal PROD metadata")
        elif args.require_t2:
            t2 = version == "2.3.0" and isinstance(stage, str) and re.fullmatch(r"T2(?:-K)?-Beta\.[1-9][0-9]*", stage) and int(build) > 23
            patch = version == "2.3.1" and isinstance(stage, str) and re.fullmatch(r"T2-PATCH-Beta\.[1-9][0-9]*", stage) and int(build) > 72
            ui_rc = version == "2.3.2" and isinstance(stage, str) and re.fullmatch(r"T2-PATCH-RC\.[1-9][0-9]*", stage) and int(build) > 94
            if not (t2 or patch or ui_rc) or "SengenBuildChannel" in metadata:
                raise ValueError("T2 requires an authorized T2 or patch stage; 2.3.2 requires T2-PATCH-RC.N and build above 94; normal PROD metadata only")
        elif args.require_public_23:
            if (version not in ("2.3.0", "2.3.1", "2.3.2") or re.fullmatch(r"[1-9][0-9]*", build) is None
                    or any(k in metadata for k in ("SengenStageVersion", "SengenBuildChannel"))):
                raise ValueError("Public 2.3.x requires a pure version and no private metadata")
            if int(args.after_build) < (95 if version == "2.3.2" else 78 if version == "2.3.1" else PUBLIC_23_KNOWN_USED_BUILD):
                raise ValueError(f"Public 2.3.0 after-build is below verified Build {PUBLIC_23_KNOWN_USED_BUILD}")
            if int(build) <= int(args.after_build):
                raise ValueError("Public 2.3.0 build must exceed the highest verified used build")
        elif args.require_public_21:
            if (version, build) != ("2.1.0", "18") or any(k in metadata for k in ("SengenStageVersion", "SengenBuildChannel")):
                raise ValueError("Public 2.1.0 requires build 18 without private metadata")
        elif stage is not None:
            raise ValueError("Stage metadata requires an explicit private stage build lane")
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
