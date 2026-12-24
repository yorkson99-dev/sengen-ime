"""Stage exact public Build 79 inputs in a separate clean engine checkout."""
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
from zipfile import ZipFile


def sha(data):
    return hashlib.sha256(data).hexdigest()


setup, root = map(Path, sys.argv[1:])
root = root.resolve()
delivery = Path(__file__).resolve().parents[1] / "source/2.3.1"
rebuild = delivery / "rebuild"
manifest = json.loads((rebuild / "RELEASE-MANIFEST.json").read_text())
build_root = root / "LexiconZone/Build"
verification = build_root / "r91-public-corresponding-source"
setup_bytes = setup.read_bytes()
if sha(setup_bytes) != manifest["setup_sha256"]:
    sys.exit("Setup ZIP fingerprint mismatch")
files = {}
for name, claim in manifest["rebuild_validation_inputs"].items():
    data = (rebuild / name).read_bytes()
    if sha(data) != claim["sha256"]:
        sys.exit(f"Verification input fingerprint mismatch: {name}")
    files[verification / name] = data

with ZipFile(io.BytesIO(setup_bytes)) as outer:
    resources = "SengenSetup.app/Contents/Resources/"
    with ZipFile(io.BytesIO(outer.read(resources + "SengenPayload.zip"))) as payload:
        with ZipFile(rebuild / "Sengen-R91-CorrespondingSource.zip") as source:
            for destination, claim in manifest["assets"].items():
                archive = payload if claim["source"] == "SengenPayload.zip" else source
                data = archive.read(claim["member"])
                if sha(data) != claim["sha256"]:
                    sys.exit(f"Asset fingerprint mismatch: {destination}")
                files[build_root / destination] = data

head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()
prefix = "t2-split-r91-public/"
receipt = {
    "schema": "sengen.public-23.inputs.v1",
    "source_sha": head,
    "after_build": "78",
    "build": "79",
    "asset_set": prefix[:-1],
    "language_sha256": manifest["assets"][prefix + "ChihaneLanguage.txtMap"]["sha256"],
    "functional_sha256": manifest["assets"][prefix + "SengenFunctional.txtMap"]["sha256"],
    "split_receipt_sha256": manifest["assets"][prefix + "split-receipt.json"]["sha256"],
}
receipt_path = build_root / "public-23-inputs.json"
files[receipt_path] = (json.dumps(receipt, sort_keys=True) + "\n").encode()
for path, data in files.items():
    if path.exists() and path.read_bytes() != data:
        sys.exit(f"Refusing to replace {path}")
for path, data in files.items():
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
print(receipt_path)
