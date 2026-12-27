#!/usr/bin/env python3
"""Private T1-R6 asset intake. Never activates, installs or overwrites product assets."""
import argparse
import hashlib
import io
import json
import math
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parent.parent
OWNER = '98bc2d5559ed323084f83c99d02b23fb80c7454425080b3ae6381b00c7d283a6'
LEARNING = '8155e1c0f4504b5af581a1ec348828746f9860b3d4752db5172e37faeb715deb'
LANGUAGE = '4485648b54a633e58424b8ab5f939f9cbacca934425fa80ed462c7e8ab22f7de'
BASE_LANGUAGE = '8756dc63ea598e63e8268b9492fd09dff6f95784d5e750c4f1270412d0eac59c'
EXCLUSION = '384ab0c064a2d4b4e6de3201f4494da142423b3921bb3b6ad611c42279695497'
LEDGER = 'db5104c186440b86a7faa6c33ee83b7a6db50311225d43cf5d790465abd00671'
MOE = '5bab99dac44ad7a6ccdcf481e770e8aca05ede7445c4cc25b8199e0e5df64cf2'
LICENSE = '0bb35da2444915b3b747e57b0b5833698b54dc439edb0e3b2873bef74bb259b6'
FUNCTIONAL = 'ea86cd5de0030c27528ad86ce992381633ab40fe13647a9f8cb84d0625c11cbf'
EMPTY = hashlib.sha256(b'').hexdigest()
SCHEMA = 'sengen.t1.r6-assets.v2'
V = '#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES'
K = '#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP'


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def pinned(path, digest, limit=32*1024*1024):
    require(path.is_file() and not path.is_symlink(), f'Missing or linked input: {path}')
    require(path.stat().st_size <= limit, f'Input exceeds size limit: {path}')
    data = path.read_bytes()
    require(len(data) <= limit and sha(data) == digest, f'Input fingerprint mismatch: {path}')
    return data


def archive(path, digest, manifest):
    with zipfile.ZipFile(io.BytesIO(pinned(path, digest))) as z:
        names = z.namelist()
        require(len(names) == len(set(names)) and all('/' not in n and '\\' not in n for n in names), 'Invalid archive layout')
        require(sum(i.file_size for i in z.infolist()) <= 32*1024*1024, 'Archive too large')
        files = {n: z.read(n) for n in names}
    hashes = json.loads(files.pop(manifest))
    require(hashes == {n: sha(b) for n, b in files.items()}, 'Archive member manifest mismatch')
    return files


def canonical_lines(data):
    text = data.decode('utf-8')
    require(text.endswith('\n') and '\r' not in text, 'Noncanonical UTF-8 input')
    return text[:-1].split('\n')


def parse_typing(data):
    lines = canonical_lines(data)
    v, k = lines.index(V), lines.index(K)
    require(lines[0] == '#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER' and 0 < v < k and lines.count(V) == lines.count(K) == 1, 'Invalid TextMap markers')
    header = dict(line.split('\t') for line in lines[1:v])
    rows = lines[v+1:k]
    keys = lines[k+1:]
    require(len(header) == v-1 and header.get('VERSION') == '2.0' and header.get('TYPE') == 'TYPING' and header.get('READING_SEPARATOR') == '-' and header.get('ENTRY_COUNT') == str(len(rows)) and header.get('KEY_COUNT') == str(len(keys)), 'Invalid TextMap header')
    pairs, seen, offset = {}, set(), 0
    for line in keys:
        key, start, count = line.split('\t')
        n = int(count)
        require(key and not key.startswith('_') and key not in seen and start == str(offset) and count == str(n) and 0 < n <= len(rows)-offset, 'Invalid TextMap key range')
        seen.add(key)
        for row in rows[offset:offset+n]:
            score, marker, word = row.split('\t')
            require(score.startswith('@') and math.isfinite(float(score[1:])) and marker == '\x07' and word and (word, key) not in pairs, 'Unsupported or duplicate TextMap row')
            pairs[word, key] = score
        offset += n
    require(offset == len(rows), 'Unindexed TextMap rows')
    return pairs, seen


def inspect_inputs(owner, learning, swift_source):
    a = archive(owner, OWNER, 'delivery-manifest.json')
    b = archive(learning, LEARNING, 'manifest.json')
    language = a['ChihaneLanguage-R6-owner-converged.txtMap']
    exclusion = a['common-exclusion-pairs.tsv']
    ledger = b['reading-admission.tsv']
    require((sha(language), sha(exclusion), sha(ledger)) == (LANGUAGE, EXCLUSION, LEDGER), 'Asset fingerprint mismatch')
    pairs, keys = parse_typing(language)
    rows = canonical_lines(exclusion)
    require(rows[0] == 'word\treading', 'Invalid exclusion header')
    excluded = {tuple(l.split('\t')) for l in rows[1:]}
    require(len(rows) == 97 and len(excluded) == 96 and all(len(p) == 2 and len(p[0]) == 1 and '-' not in p[1] for p in excluded), 'Invalid exclusion set')
    rows = canonical_lines(ledger)
    require(rows[0] == 'word\treading\tadmission\treason', 'Invalid admission header')
    flags = {}
    for row in rows[1:]:
        w, r, status, reason = row.split('\t')
        require((w,r) not in flags and len(w) == 1 and '-' not in r and reason and status in {'excluded','admitted_limited'}, 'Invalid admission row')
        flags[w,r] = status
    limited = {p for p,s in flags.items() if s == 'admitted_limited'}
    require({p for p,s in flags.items() if s == 'excluded'} == excluded and len(limited) == 47 and not excluded & pairs.keys() and limited <= pairs.keys(), 'Admission sets disagree')
    require(len(pairs) == 207221 and len(keys) == 103787 and sum('-' in r for w,r in pairs) == 112037, 'Unexpected main asset counts')
    require(b['SengenReadingExclusions.swift'] == (swift_source.parent/'SengenReadingExclusions.swift').read_bytes(), 'Compiled R6-A index differs from generated input')
    require(swift_source.is_file() and not swift_source.is_symlink() and swift_source.read_bytes() == b['SengenReadingLearningAdmission.swift'], 'Compiled R6-E index differs from generated input')
    require(a['MOE-supplement-delta-private.tsv'] == b'', 'Expected zero eligible MOE difference')
    return a, b, pairs, keys, excluded, limited


def validate_transition(baseline, trial, excluded):
    old, old_keys = parse_typing(baseline)
    new, new_keys = parse_typing(trial)
    require(old_keys == new_keys and old.keys() - new.keys() == excluded and new.keys() <= old.keys(), 'Unexpected key or pair changes')
    require({w for w,r in old} == {w for w,r in new}, 'Glyph coverage changed')
    require(all(old[p] == new[p] for p in new if '-' in p[1]), 'Multiword score changed')
    return sum(old[p] != new[p] for p in new)


def verify_r6_directory(path, *, bundle=False):
    """Verify the fixed R6 inputs, not a self-asserted mutable receipt."""
    names = {'ChihaneLanguage.txtMap': LANGUAGE, 'SengenFunctional.txtMap': FUNCTIONAL,
             'SengenMOEIndex.tsv': EMPTY, 'dict_concised_2014_20260929.zip': MOE,
             'MOE-Use-Statement.pdf': LICENSE}
    wanted = set(names) | {'split-receipt.json', 'SengenMOEManifest.json'}
    require(path.is_dir() and not path.is_symlink(), 'Invalid R6 asset root')
    if bundle:
        found = {n: [] for n in wanted}
        for p in path.rglob('*'):
            require(p.name != 'VanguardFactoryDict4Typing.txtMap', 'Legacy combined asset in R6 bundle')
            if p.name in found:
                found[p.name].append(p)
        require(all(len(v) == 1 for v in found.values()), 'Missing or duplicate R6 asset')
        files = {n: v[0] for n, v in found.items()}
        require(len({p.parent for p in files.values()}) == 1, 'R6 resources must share one bundle')
        for p in files.values():
            require(not any(x.is_symlink() for x in p.parents if x != path and path in x.parents), 'Linked resource directory')
    else:
        files = {n: path/n if n in {'ChihaneLanguage.txtMap','SengenFunctional.txtMap','split-receipt.json'} else path/'MOE'/n for n in wanted}
        require(not (path/'MOE').is_symlink(), 'Linked MOE directory')
        pinned(path/'common-exclusion-pairs.tsv', EXCLUSION)
        pinned(path/'reading-admission.tsv', LEDGER)
        policy_dir = ROOT/'Packages/SengenCore/Sources/ChihaneLexicon'
        pinned(policy_dir/'SengenReadingExclusions.swift', 'f22c1ce1daa0d25d7c38a5247a305fde8679a433d4c0282fc2c5604c0f32fbea')
        pinned(policy_dir/'SengenReadingLearningAdmission.swift', '4121078c10920902a8899e52b3e0a5df04752e8cd9bac758e730cbdf1422d568')
    for name, digest in names.items():
        pinned(files[name], digest)
    def read_json(name):
        p = files[name]
        require(p.is_file() and not p.is_symlink() and p.stat().st_size <= 65536, 'Invalid R6 receipt')
        return json.loads(p.read_bytes())
    m = read_json('SengenMOEManifest.json')
    require(m.get('version') == '2014_20260929' and m.get('source_sha256') == MOE
            and m.get('license_sha256') == LICENSE and m.get('factory_sha256') == LANGUAGE
            and m.get('index_sha256') == EMPTY and m.get('added_pairs') == 0
            and m.get('index_bytes') == 0 and m.get('eligible_pairs') == 45892
            and m.get('admission') == dict(policy_sha256=EXCLUSION, factory_sha256=LANGUAGE,
                blocked_single_pairs=96, blocked_source_pairs=6, admitted_source_pairs=45886),
            'MOE admission manifest mismatch')
    receipt = dict(schema=SCHEMA, baselineLanguageSha=BASE_LANGUAGE, languageSha=LANGUAGE,
                   functionalSha=FUNCTIONAL, exclusionSha=EXCLUSION, ledgerSha=LEDGER,
                   moeManifestSha=sha(files['SengenMOEManifest.json'].read_bytes()),
                   languagePairs=207221, functionalGroups=959, removedPairs=96, limitedPairs=47)
    require(read_json('split-receipt.json') == receipt, 'R6 split receipt mismatch')
    return receipt


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--owner', type=Path)
    p.add_argument('--learning', type=Path)
    verification = p.add_mutually_exclusive_group()
    verification.add_argument('--verify-stage', type=Path)
    verification.add_argument('--verify-bundle', type=Path)
    p.add_argument('--merged', type=Path)
    p.add_argument('--baseline-dir', type=Path)
    p.add_argument('--moe-archive', type=Path)
    p.add_argument('--moe-license', type=Path)
    p.add_argument('--output', type=Path)
    args = p.parse_args()
    if args.verify_stage or args.verify_bundle:
        require(not any((args.owner,args.learning,args.merged,args.baseline_dir,args.moe_archive,args.moe_license,args.output)), 'Verification mode is read-only and exclusive')
        print(json.dumps(verify_r6_directory(args.verify_stage or args.verify_bundle,bundle=args.verify_bundle is not None),indent=2))
        return
    require(args.owner and args.learning, 'Both private trial archives are required')
    a,b,pairs,keys,excluded,limited = inspect_inputs(args.owner,args.learning,ROOT/'Packages/SengenCore/Sources/ChihaneLexicon/SengenReadingLearningAdmission.swift')
    report = dict(scope='PRIVATE_INTAKE_ONLY', language_sha256=LANGUAGE, ledger_sha256=LEDGER, exclusions=len(excluded), limited=len(limited), pairs=len(pairs), keys=len(keys), assets='PASS', full_staging='NOT_RUN')
    if args.output is None:
        require(not any((args.merged,args.baseline_dir,args.moe_archive,args.moe_license)), 'Specify --output with all staging inputs')
        print(json.dumps(report, indent=2)); return
    require(all((args.merged,args.baseline_dir,args.moe_archive,args.moe_license)), 'Full staging requires frozen split and both official originals')
    require(not args.output.exists() and not args.output.is_symlink() and args.output.parent.is_dir(), 'Output must be a new directory')
    require(args.baseline_dir.is_dir() and not args.baseline_dir.is_symlink(), 'Invalid baseline directory')
    pinned(args.moe_archive,MOE); pinned(args.moe_license,LICENSE)
    baseline = pinned(args.baseline_dir/'ChihaneLanguage.txtMap',BASE_LANGUAGE)
    report['changed_surviving_scores'] = validate_transition(baseline,a['ChihaneLanguage-R6-owner-converged.txtMap'],excluded)
    result = subprocess.run(['node',str(ROOT/'Scripts/sengen-split-t0-assets.mjs'),'--verify-split-directory',str(args.merged),str(args.baseline_dir)], check=True,capture_output=True,text=True)
    receipt = json.loads(result.stdout)
    functional = pinned(args.baseline_dir/'SengenFunctional.txtMap',receipt['functionalSha'])
    require(receipt['languageSha'] == BASE_LANGUAGE and receipt['functionalSha'] == FUNCTIONAL and receipt['stats']['functionalGroups'] == 959, 'Frozen split identity differs')
    with tempfile.TemporaryDirectory(prefix='r6-intake-',dir=args.output.parent) as tmp:
        work = Path(tmp)
        for name,data in [('ChihaneLanguage.txtMap',a['ChihaneLanguage-R6-owner-converged.txtMap']),('SengenFunctional.txtMap',functional),('common-exclusion-pairs.tsv',a['common-exclusion-pairs.tsv']),('reading-admission.tsv',b['reading-admission.tsv'])]:
            (work/name).write_bytes(data)
        moe_dir = work/'MOE'
        subprocess.run(['python3',str(ROOT/'Scripts/build-moe-lexicon.py'),'--archive',str(args.moe_archive),'--license',str(args.moe_license),'--factory',str(work/'ChihaneLanguage.txtMap'),'--output',str(moe_dir),'--admission',str(work/'common-exclusion-pairs.tsv'),'--admission-sha256',EXCLUSION,'--factory-sha256',LANGUAGE], check=True,capture_output=True)
        m = json.loads((moe_dir/'SengenMOEManifest.json').read_text())
        require(m['added_pairs'] == 0 and m['admission']['admitted_source_pairs'] == 45886 and m['admission']['blocked_source_pairs'] == 6 and (moe_dir/'SengenMOEIndex.tsv').read_bytes() == b'', 'Unexpected MOE difference')
        split_receipt = dict(schema=SCHEMA, baselineLanguageSha=BASE_LANGUAGE, languageSha=LANGUAGE,
                             functionalSha=FUNCTIONAL, exclusionSha=EXCLUSION, ledgerSha=LEDGER,
                             moeManifestSha=sha((moe_dir/'SengenMOEManifest.json').read_bytes()),
                             languagePairs=207221, functionalGroups=959, removedPairs=96, limitedPairs=47)
        (work/'split-receipt.json').write_text(json.dumps(split_receipt,indent=2)+'\n')
        verify_r6_directory(work)
        report.update(full_staging='PASS',functional_sha256=sha(functional),baseline_language_sha256=BASE_LANGUAGE,moe_manifest_sha256=sha((moe_dir/'SengenMOEManifest.json').read_bytes()),runtime='NOT_RUN')
        (work/'intake-receipt.json').write_text(json.dumps(report,indent=2)+'\n')
        # Exclusive destination, never replace the active split or resource directories.
        args.output.mkdir(mode=0o700)
        try:
            for item in work.iterdir():
                if item.is_dir(): shutil.copytree(item,args.output/item.name)
                else: shutil.copyfile(item,args.output/item.name)
        except Exception:
            shutil.rmtree(args.output)
            raise
    print(json.dumps(report,indent=2))


if __name__ == '__main__':
    main()
