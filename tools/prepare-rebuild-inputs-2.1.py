#!/usr/bin/env python3
"""Prepare a new local Build 18 overlay from two lawfully obtained fixed ZIPs."""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

NEW_ZIP = "e80900abea2aeefe76a46886882e48ea2314170c3497c3e59b8ca8e240cee8d6"
NEW_PAYLOAD = "01d0271ce6d50100241522922f0e5dbb096ec9d6b16841f30327280dd9185870"
RESOURCE = "Sengen.app/Contents/Resources/SengenMacOS_SengenMacOS.bundle/Contents/Resources/"
OLD_MOE = Path("Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Resources")
MOE = Path("Packages/SengenMacOS/Sources/SengenMacOS/Resources")
MAP = Path("LexiconZone/Build/VanguardFactoryDict4Typing.txtMap")
PINS = {
    "ChihaneLanguage.txtMap": "8756dc63ea598e63e8268b9492fd09dff6f95784d5e750c4f1270412d0eac59c",
    "SengenFunctional.txtMap": "ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf",
}

def prepare(legacy, current, checkout, output):
    # Use the unchanged v2.0.0 tool and its member/hash verification helpers.
    from runpy import run_path
    tool_path = Path(__file__).with_name("prepare-rebuild-inputs.py")
    old = run_path(str(tool_path))
    sha, member, copy_member = (old[name] for name in ("sha", "member", "copy_member"))
    output = output.absolute()
    if output.exists() or output.is_symlink() or not output.parent.is_dir():
        raise ValueError("output must be a new directory below an existing parent")
    if current.is_symlink() or not current.is_file() or sha(current) != NEW_ZIP:
        raise ValueError("Build 18 ZIP digest mismatch")
    splitter = (checkout / "Scripts/sengen-split-t0-assets.mjs").resolve()
    if not splitter.is_file():
        raise ValueError("the Build 18 source tree is required")
    with tempfile.TemporaryDirectory(prefix=".sengen-build18-", dir=output.parent) as name:
        work = Path(name)
        old_tree = work / "legacy"
        old_receipt = old["prepare"](legacy, old_tree)
        new_tree = work / "overlay"
        new_tree.mkdir()
        for entry in old_receipt.values():
            rel = Path(entry["destination"])
            target = new_tree / (MOE / rel.name if rel.parent == OLD_MOE else rel)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(old_tree / rel, target)
            if sha(target) != entry["sha256"]:
                raise ValueError(f"staged input mismatch: {target.name}")
        split = new_tree / "LexiconZone/Build/t0m-split"
        subprocess.run(
            ["node", str(splitter), "--split-frozen-t0", str(new_tree / MAP), str(split)],
            cwd=checkout, check=True, stdout=subprocess.DEVNULL,
        )
        snapshot = work / "build18.zip"
        shutil.copyfile(current, snapshot)
        if sha(snapshot) != NEW_ZIP:
            raise ValueError("Build 18 ZIP changed during copy")
        checked = {}
        with zipfile.ZipFile(snapshot) as outer:
            payload = work / "payload.zip"
            setup = "SengenSetup.app/Contents/Resources/"
            copy_member(outer, member(outer, setup, "SengenPayload.zip", True), payload, NEW_PAYLOAD)
            video = "SengenActivationTutorial.mp4"
            checked[video] = copy_member(outer, member(outer, setup, video, True), work / video,
                                         sha(new_tree / "Scripts/Resources" / video))
            with zipfile.ZipFile(payload) as app:
                for name in (*PINS, "split-receipt.json", *(p.name for p in (new_tree / MOE).iterdir())):
                    staged = split / name if name in PINS or name == "split-receipt.json" else new_tree / MOE / name
                    expected = PINS.get(name, sha(staged))
                    if sha(staged) != expected:
                        raise ValueError(f"derived resource mismatch: {name}")
                    checked[name] = copy_member(app, member(app, RESOURCE, name, True), work / name, expected)
        (new_tree / "REBUILD-INPUTS-2.1-RECEIPT.json").write_text(json.dumps({
            "version": "2.1.0", "build": 18, "legacyZipSha256": old["ZIP_SHA"],
            "build18ZipSha256": NEW_ZIP, "legacyInputs": old_receipt, "verifiedBuild18Resources": checked,
            "status": "LOCAL_TECHNICAL_INPUTS_VERIFIED_NOT_BUILT",
        }, ensure_ascii=False, indent=2) + "\n")
        output.mkdir()
        try:
            shutil.copytree(new_tree, output, dirs_exist_ok=True)
        except BaseException:
            shutil.rmtree(output)
            raise

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("legacy_zip", "build18_zip", "source", "new_overlay"):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    try:
        prepare(args.legacy_zip, args.build18_zip, args.source, args.new_overlay)
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile, subprocess.CalledProcessError) as exc:
        parser.exit(2, f"BLOCKED: {exc}\n")
    print("Build 18 fixed inputs verified; local rebuild overlay created.")
