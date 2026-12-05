#!/usr/bin/env python3
"""Prepare six fixed build inputs from a lawfully obtained Sengen 2.0.0 ZIP."""
import argparse
import hashlib
import json
import shutil
import stat
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

ZIP_SHA = '8742aa1eaf8027c08ab90dbd52f115239a4eca271ffe7ece19337668a58d7f94'
PAYLOAD_SHA = '27598e1e9812b0d4561e48dc110803241538199546ffa9605bd2def06d94c19e'
SETUP = 'SengenSetup.app/Contents/Resources/'
APP = 'Sengen.app/Contents/Resources/'
MOE = 'Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Resources/'
INPUTS = {
    'VanguardFactoryDict4Typing.txtMap': ('LexiconZone/Build/VanguardFactoryDict4Typing.txtMap', '6b3fa4e1303464032d370bad021d364e0625766dd89162fcdd776fd814da1ab3'),
    'SengenMOEIndex.tsv': (MOE+'SengenMOEIndex.tsv', '2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910'),
    'SengenMOEManifest.json': (MOE+'SengenMOEManifest.json', None),
    'dict_concised_2014_20260929.zip': (MOE+'dict_concised_2014_20260929.zip', '5bab99dac44ad7a6ccdcf481e770e8aca05ede7445c4cc25b8199e0e5df64cf2'),
    'MOE-Use-Statement.pdf': (MOE+'MOE-Use-Statement.pdf', '0bb35da2444915b3b747e57b0b5833698b54dc439edb0e3b2873bef74bb259b6'),
    'SengenActivationTutorial.mp4': ('Scripts/Resources/SengenActivationTutorial.mp4', '9571448eee0f8926d9cfe911ac7049f2e86adba5d0388ef0e37d1acb5e447d98'),
}


def sha(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def member(z, prefix, name, exact=False):
    matches = [x for x in z.infolist() if x.filename.startswith(prefix)
               and PurePosixPath(x.filename).name == name
               and (not exact or x.filename == prefix+name)]
    if len(matches) != 1:
        raise ValueError(f'expected one member: {name}; got {len(matches)}')
    info = matches[0]
    mode = info.external_attr >> 16
    if (info.is_dir() or stat.S_IFMT(mode) not in (0, stat.S_IFREG)
            or '\\' in info.filename or '..' in PurePosixPath(info.filename).parts):
        raise ValueError(f'unsafe member: {name}')
    return info


def copy_member(z, info, target, expected):
    target.parent.mkdir(parents=True, exist_ok=True)
    with z.open(info) as src, target.open('xb') as dst:
        shutil.copyfileobj(src, dst, 1024 * 1024)
    actual = sha(target)
    if expected is not None and actual != expected:
        raise ValueError(f'SHA-256 mismatch: {target.name}')
    return actual


def prepare(archive, output, zip_sha=ZIP_SHA, payload_sha=PAYLOAD_SHA, inputs=INPUTS):
    archive, output = Path(archive), Path(output)
    if not archive.is_file() or archive.is_symlink() or output.exists() or output.is_symlink():
        raise ValueError('use a regular input ZIP and a new output directory')
    if sha(archive) != zip_sha:
        raise ValueError('fixed ZIP SHA-256 mismatch')
    output = output.absolute()
    if not output.parent.is_dir():
        raise ValueError('output parent must exist')
    with tempfile.TemporaryDirectory(prefix='.sengen-inputs-', dir=output.parent) as tmp:
        work = Path(tmp)
        snapshot = work/'input.zip'
        shutil.copyfile(archive, snapshot)
        if sha(snapshot) != zip_sha:
            raise ValueError('input changed during copy')
        overlay = work/'overlay'
        overlay.mkdir()
        receipt = {}
        with zipfile.ZipFile(snapshot) as outer:
            payload = work/'payload.zip'
            copy_member(outer, member(outer, SETUP, 'SengenPayload.zip', True), payload, payload_sha)
            with zipfile.ZipFile(payload) as inner:
                for name, (rel, expected) in inputs.items():
                    z, prefix, exact = (outer, SETUP, True) if name.endswith('.mp4') else (inner, APP, False)
                    info = member(z, prefix, name, exact)
                    digest = copy_member(z, info, overlay/rel, expected)
                    receipt[name] = {'source_member': info.filename, 'destination': rel, 'sha256': digest}
        manifest = json.loads((overlay/inputs['SengenMOEManifest.json'][0]).read_text(encoding='utf-8'))
        for key, name in [('source_sha256', 'dict_concised_2014_20260929.zip'), ('license_sha256', 'MOE-Use-Statement.pdf'), ('index_sha256', 'SengenMOEIndex.tsv')]:
            if manifest.get(key) != receipt[name]['sha256']:
                raise ValueError(f'MOE manifest mismatch: {key}')
        # The MOE index is a frozen historical supplement; do not infer its factory_sha256 equals Chihane.
        (overlay/'REBUILD-INPUTS-RECEIPT.json').write_text(json.dumps({'version':'2.0.0','build':15,'zip_sha256':zip_sha,'inputs':receipt,'status':'EXTRACTED_AND_HASH_VERIFIED_NOT_BUILT'}, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
        output.mkdir(exist_ok=False)
        try:
            shutil.copytree(overlay, output, dirs_exist_ok=True)
        except BaseException:
            shutil.rmtree(output)
            raise
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('zip', type=Path)
    parser.add_argument('output', type=Path, help='new overlay directory; never the existing source root')
    args = parser.parse_args()
    try:
        prepare(args.zip, args.output)
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile) as e:
        parser.exit(2, f'BLOCKED: {e}\n')
    print('Six fixed inputs verified. No build, installation, or network action performed.')


if __name__ == '__main__':
    main()
