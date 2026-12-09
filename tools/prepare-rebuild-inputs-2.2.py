#!/usr/bin/env python3
"""Recover the pinned R6 v2 build inputs from the published Build 23 package."""
import argparse
import json
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import zipfile

ZIP_SHA = "5dccc9b82b8f6f646d1f167425bafb66a0ffa6d8eae4b085d339421558a59989"
PAYLOAD_SHA = "42d53df1f4256c3a45d4194fb8bb238c2a301713395f694423f5fc39a16d5b43"
VIDEO_SHA = "9571448eee0f8926d9cfe911ac7049f2e86adba5d0388ef0e37d1acb5e447d98"
APP_RES = "Sengen.app/Contents/Resources/SengenMacOS_SengenMacOS.bundle/Contents/Resources/"
SETUP_RES = "SengenSetup.app/Contents/Resources/"


def prepare(archive, source, output):
    helpers = runpy.run_path(str(Path(__file__).with_name("prepare-rebuild-inputs.py")))
    sha, member, copy_member = (helpers[k] for k in ("sha", "member", "copy_member"))
    if archive.is_symlink() or not archive.is_file() or sha(archive) != ZIP_SHA:
        raise ValueError("Build 23 ZIP SHA-256 mismatch")
    if output.exists() or output.is_symlink() or not output.parent.is_dir():
        raise ValueError("output must be a new directory under an existing parent")
    with tempfile.TemporaryDirectory(prefix=".sengen-build23-", dir=output.parent) as directory:
        work = Path(directory)
        snapshot = work / "build23.zip"
        shutil.copyfile(archive, snapshot)
        if sha(snapshot) != ZIP_SHA:
            raise ValueError("Build 23 ZIP changed during copy")
        overlay = work / "overlay"
        stage = overlay / "LexiconZone/Build/t1-r6-split"
        with zipfile.ZipFile(snapshot) as outer:
            payload = work / "payload.zip"
            copy_member(outer, member(outer, SETUP_RES, "SengenPayload.zip", True), payload, PAYLOAD_SHA)
            video = "SengenActivationTutorial.mp4"
            copy_member(outer, member(outer, SETUP_RES, video, True),
                        overlay / "Scripts/Resources" / video, VIDEO_SHA)
        with zipfile.ZipFile(payload) as app:
            for name in ("ChihaneLanguage.txtMap", "SengenFunctional.txtMap", "split-receipt.json"):
                copy_member(app, member(app, APP_RES, name, True), stage / name, None)
            for name in ("SengenMOEIndex.tsv", "SengenMOEManifest.json",
                         "dict_concised_2014_20260929.zip", "MOE-Use-Statement.pdf"):
                copy_member(app, member(app, APP_RES, name, True), stage / "MOE" / name, None)
        for name in ("common-exclusion-pairs.tsv", "reading-admission.tsv"):
            shutil.copyfile(source / "RebuildInputs" / name, stage / name)
        checker = source.resolve() / "Scripts/prepare-t1-r6-assets.py"
        receipt = subprocess.check_output([sys.executable, str(checker), "--verify-stage", str(stage)], text=True)
        (overlay / "REBUILD-INPUTS-2.2-RECEIPT.json").write_text(
            json.dumps({"build": 23, "zip_sha256": ZIP_SHA, "r6": json.loads(receipt)}, indent=2) + "\n"
        )
        output.mkdir()
        shutil.copytree(overlay, output, dirs_exist_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("build23_zip", "source", "new_overlay"):
        parser.add_argument(field, type=lambda s: Path(s).absolute())
    args = parser.parse_args()
    try:
        prepare(args.build23_zip, args.source, args.new_overlay)
    except (OSError, ValueError, zipfile.BadZipFile, subprocess.CalledProcessError) as exc:
        parser.exit(2, f"BLOCKED: {exc}\n")
    print("Build 23 fixed R6 v2 inputs verified; local rebuild overlay created.")
