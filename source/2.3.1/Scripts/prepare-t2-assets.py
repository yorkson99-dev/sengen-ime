#!/usr/bin/env python3
"""T2 independent asset staging. Never reads a combined TextMap or installs an App."""
import argparse
import hashlib
import importlib.util
import json
import os
import plistlib
import re
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location('r6_assets', Path(__file__).with_name('prepare-t1-r6-assets.py'))
r6 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r6)
FUNCTION_SOURCE = '85260949a6ba8912c33ca79dff5caf0bfdf7351fa396c72fb5b1daab41555b49'
FUNCTION_TSV = ROOT/'data/chihane/functional/vanguard-4.9.2.tsv'
SCHEMA = 'sengen.t2.independent-assets.v1'
LANGUAGE_FILES = {'ChihaneLanguage.txtMap': r6.LANGUAGE, 'common-exclusion-pairs.tsv': r6.EXCLUSION,
                  'reading-admission.tsv': r6.LEDGER, 'MOE/SengenMOEIndex.tsv': r6.EMPTY,
                  'MOE/dict_concised_2014_20260929.zip': r6.MOE, 'MOE/MOE-Use-Statement.pdf': r6.LICENSE}


def functional_map(source, counts=None):
    """Produce canonical functional TextMap directly from the authoritative TSV."""
    counts = {4:223, 9:728, 10:8} if counts is None else counts
    groups, seen, actual = {}, set(), {}
    for line in r6.canonical_lines(source):
        key, kind, value = line.split('\t')
        r6.require(key and value and kind in {'>4','>9','>10'} and (kind == '>4') == key.startswith('_'), 'Invalid functional group')
        identity = (key, kind)
        r6.require(identity not in seen, 'Duplicate functional group')
        seen.add(identity)
        ty = int(kind[1:])
        actual[ty] = actual.get(ty, 0) + 1
        groups.setdefault(key, []).append(kind+'\t'+value)
    r6.require(actual == counts, 'Functional count mismatch')
    if counts.get(4) == 223:
        r6.require(all(('_letter_'+c, '>4') in seen for c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'), 'Missing Shift letter')
    rows, keys = [], []
    for key in sorted(groups, key=lambda x: x.encode('utf-16-be')):
        group = groups[key]
        keys.append(f'{key}\t{len(rows)}\t{len(group)}')
        rows.extend(group)
    header = ['#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER','VERSION\t2.0','TYPE\tTYPING','READING_SEPARATOR\t-',
              'DEFAULT_PROB_4\t0','DEFAULT_PROB_9\t-13','DEFAULT_PROB_10\t-1',
              f'ENTRY_COUNT\t{len(rows)}',f'KEY_COUNT\t{len(keys)}']
    return ('\n'.join(header+[r6.V]+rows+[r6.K]+keys)+'\n').encode('utf-8')


def stage_receipt(kind, path=None):
    if kind == 'functional':
        return dict(schema=SCHEMA, kind=kind, version='4.9.2', source_sha256=FUNCTION_SOURCE,
                    files={'SengenFunctional.txtMap':r6.FUNCTIONAL}, groups=959,
                    rights='docs/third-party/VanguardLexicon/')
    return dict(schema=SCHEMA, kind=kind, version='2.2.0-R6-v2', owner_sha256=r6.OWNER,
                learning_sha256=r6.LEARNING, files=LANGUAGE_FILES, pairs=207221,
                excluded=96, limited=47, rights='MOE/MOE-Use-Statement.pdf',
                auxiliary_sha256={name:r6.sha((path/name).read_bytes()) for name in
                    ('MOE/SengenMOEManifest.json','MOE/audit.tsv','MOE/needs-review.tsv')})


def write_json(path, obj):
    path.write_text(json.dumps(obj, indent=2, sort_keys=True)+'\n', encoding='utf-8')


def read_json(path):
    r6.require(path.is_file() and not path.is_symlink() and path.stat().st_size <= 65536, 'Invalid receipt')
    return json.loads(path.read_bytes())


def new_directory(output, populate):
    """Exclusive output; cleanup only the directory this invocation created."""
    r6.require(output.parent.is_dir() and not output.parent.is_symlink(), 'Invalid output parent')
    output.mkdir(mode=0o700)
    try:
        populate(output)
    except BaseException:
        shutil.rmtree(output)
        raise


def stage_functional(output):
    data = functional_map(r6.pinned(FUNCTION_TSV, FUNCTION_SOURCE, 1024*1024))
    r6.require(r6.sha(data) == r6.FUNCTIONAL, 'Functional product fingerprint mismatch')
    def populate(work):
        (work/'SengenFunctional.txtMap').write_bytes(data)
        write_json(work/'asset-receipt.json', stage_receipt('functional'))
    new_directory(output, populate)


def stage_language(output, owner, learning, moe_archive, moe_license):
    a,b,*_ = r6.inspect_inputs(owner, learning, ROOT/'Packages/SengenCore/Sources/ChihaneLexicon/SengenReadingLearningAdmission.swift')
    r6.pinned(moe_archive,r6.MOE); r6.pinned(moe_license,r6.LICENSE)
    def populate(work):
        for name,data in [('ChihaneLanguage.txtMap',a['ChihaneLanguage-R6-owner-converged.txtMap']),
                          ('common-exclusion-pairs.tsv',a['common-exclusion-pairs.tsv']),('reading-admission.tsv',b['reading-admission.tsv'])]:
            (work/name).write_bytes(data)
        subprocess.run([sys.executable,str(ROOT/'Scripts/build-moe-lexicon.py'),'--archive',str(moe_archive),
                        '--license',str(moe_license),'--factory',str(work/'ChihaneLanguage.txtMap'),
                        '--output',str(work/'MOE'),'--admission',str(work/'common-exclusion-pairs.tsv'),
                        '--admission-sha256',r6.EXCLUSION,'--factory-sha256',r6.LANGUAGE],check=True)
        write_json(work/'asset-receipt.json', stage_receipt('language',work))
        verify_independent(work,'language')
    new_directory(output,populate)


def verify_independent(path, kind):
    r6.require(path.is_dir() and not path.is_symlink(), 'Invalid asset directory')
    expected = set(LANGUAGE_FILES if kind == 'language' else {'SengenFunctional.txtMap'}) | {'asset-receipt.json'}
    if kind == 'language': expected.update(('MOE/SengenMOEManifest.json','MOE/audit.tsv','MOE/needs-review.tsv'))
    actual = set()
    for p in path.rglob('*'):
        r6.require(not p.is_symlink(), 'Linked asset member')
        if p.is_file(): actual.add(p.relative_to(path).as_posix())
        else: r6.require(kind == 'language' and p == path/'MOE' and p.is_dir(), 'Unexpected directory')
    r6.require(actual == expected, 'Unexpected independent asset contents')
    if kind == 'language':
        for name in ('MOE/SengenMOEManifest.json','MOE/audit.tsv','MOE/needs-review.tsv'):
            r6.require((path/name).stat().st_size <= 32*1024*1024, 'Auxiliary file too large')
    receipt = stage_receipt(kind,path)
    r6.require(read_json(path/'asset-receipt.json') == receipt, 'Independent receipt mismatch')
    for name,digest in receipt['files'].items(): r6.pinned(path/name,digest)
    if kind == 'language':
        m = read_json(path/'MOE/SengenMOEManifest.json')
        r6.require(m.get('version') == '2014_20260929' and m.get('source_sha256') == r6.MOE
                   and m.get('license_sha256') == r6.LICENSE and m.get('factory_sha256') == r6.LANGUAGE
                   and m.get('index_sha256') == r6.EMPTY and m.get('added_pairs') == 0
                   and m.get('index_bytes') == 0 and m.get('eligible_pairs') == 45892
                   and m.get('admission') == dict(policy_sha256=r6.EXCLUSION,factory_sha256=r6.LANGUAGE,
                       blocked_single_pairs=96,blocked_source_pairs=6,admitted_source_pairs=45886), 'MOE admission mismatch')
    return receipt


def assemble(output, language, functional):
    verify_independent(language,'language'); verify_independent(functional,'functional')
    def populate(work):
        for name in LANGUAGE_FILES:
            dest=work/name; dest.parent.mkdir(parents=True,exist_ok=True)
            shutil.copyfile(language/name,dest)
        shutil.copyfile(language/'MOE/SengenMOEManifest.json',work/'MOE/SengenMOEManifest.json')
        shutil.copyfile(functional/'SengenFunctional.txtMap',work/'SengenFunctional.txtMap')
        # Compatibility receipt: same frozen bytes and R6 runtime contract.
        write_json(work/'split-receipt.json',dict(schema=r6.SCHEMA,baselineLanguageSha=r6.BASE_LANGUAGE,
            languageSha=r6.LANGUAGE,functionalSha=r6.FUNCTIONAL,exclusionSha=r6.EXCLUSION,ledgerSha=r6.LEDGER,
            moeManifestSha=r6.sha((work/'MOE/SengenMOEManifest.json').read_bytes()),languagePairs=207221,
            functionalGroups=959,removedPairs=96,limitedPairs=47))
        r6.verify_r6_directory(work)
    new_directory(output,populate)



# R80 explicitly selected immutable private set. The old R6 lane remains fixed.
R80_SET = 't2-split-r80'
R80_ZIP_SHA = '3cd88df70bc7d2076d644af5123373e49708b2e3609bfe3a162af419468e3182'
R80_FILES = {
    'ChihaneLanguage.txtMap': '0615f9cc15ab089af30f39f778b55c3e908223022d6c7882145cbf822a07f788',
    'SengenFunctional.txtMap': r6.FUNCTIONAL,
    'split-receipt.json': '03802e66fc4e41159764fe2c9ae122f8a7aae2289823ca37596317a6412e4aaa',
    'MOE/SengenMOEIndex.tsv': r6.EMPTY,
    'MOE/SengenMOEManifest.json': '3de0610ad8ac7a6c21d88401e98d50b2bdd9663c82c699bfe2451b4663b5bd18',
    'MOE/dict_concised_2014_20260929.zip': r6.MOE,
    'MOE/MOE-Use-Statement.pdf': r6.LICENSE,
    'MOE/SengenIdiomsManifest.json': '917d354279657c236cf39129088379efa6130e6d603ded8b00445466c0aa8581',
    'MOE/MOE-Idioms-Use-Statement.pdf': 'ce154de2a9fb1eee4a591d2fa0d8cef2437f82e72d21fecdd5098d85d81ac8ad',
}
R80_IDIOM_NAMES = ('SengenIdiomsManifest.json', 'MOE-Idioms-Use-Statement.pdf')


# R91 private test resource; no default, public or mutable alias.
R91_SET = 't2-split-r91'
R91_ZIP_SHA = 'f9a641b228d68b7f7130cf7cf822b97a1f23b84fe94acf3808338ea140fe63c0'
R91_FILES = dict(R80_FILES, **{
    'ChihaneLanguage.txtMap': '602928c1b3237d988fee3dbae208176fb48de0fe3a879024a7bbe504a975ae6e',
    'split-receipt.json': '97f496feb44872c38cdf5d2dc99b35d3998e9f1aca5b4da3dee7890f461ab5ce',
    'MOE/SengenMOEManifest.json': 'f43e5816f8bf12a17e84cad1760d6f2f82e66097bcacead72975a62e3f16cead',
    'MOE/SengenIdiomsManifest.json': '588dee85bcaac1bd5d1de0f6187a7ecef0a61857371590b860087f858221c7ae',
    'MOE/SengenLexiconSources.json': '79d160fa8f20bb2c559e89661488e69fc24779f4732a46073fbb150c9bce8848',
})
R91_EXTRA_NAMES = ('SengenLexiconSources.json',)


def verify_versioned(path, asset_files, *, bundle=False, recovered=False):
    r6.require(path.is_dir() and not path.is_symlink(), 'Invalid versioned asset root')
    if bundle:
        wanted = {Path(n).name: n for n in asset_files}
        reserved = {Path(n).name for n in R80_FILES.keys() | R91_FILES.keys()}
        found = {n: [] for n in wanted}
        for item in path.rglob('*'):
            r6.require(item.name != 'VanguardFactoryDict4Typing.txtMap', 'Legacy combined resource in versioned bundle')
            r6.require(item.name not in reserved or item.name in wanted, 'Resource from a different asset version')
            if item.name in found: found[item.name].append(item)
        r6.require(all(len(v) == 1 for v in found.values()), 'Missing or duplicate versioned resource')
        files = {wanted[n]: v[0] for n, v in found.items()}
        r6.require(len({p.parent for p in files.values()}) == 1, 'Versioned resources must share one bundle')
        for item in files.values():
            r6.require(not any(p.is_symlink() for p in item.parents if path in p.parents), 'Linked versioned resource directory')
    else:
        ledger_name = RECOVERED_LEDGER_NAME if recovered else 'reading-admission.tsv'
        expected = set(asset_files) | {'common-exclusion-pairs.tsv', ledger_name}
        actual = set()
        for item in path.rglob('*'):
            r6.require(not item.is_symlink(), 'Linked versioned asset')
            if item.is_file(): actual.add(item.relative_to(path).as_posix())
            else: r6.require(item == path/'MOE' and item.is_dir(), 'Unexpected versioned directory')
        r6.require(actual == expected, 'Unexpected versioned asset contents')
        r6.pinned(path/'common-exclusion-pairs.tsv', r6.EXCLUSION)
        r6.pinned(path/ledger_name, RECOVERED_LEDGER_SHA if recovered else r6.LEDGER)
        policy = ROOT/'Packages/SengenCore/Sources/ChihaneLexicon'
        r6.pinned(policy/'SengenReadingExclusions.swift', 'f22c1ce1daa0d25d7c38a5247a305fde8679a433d4c0282fc2c5604c0f32fbea')
        r6.pinned(policy/'SengenReadingLearningAdmission.swift', '4121078c10920902a8899e52b3e0a5df04752e8cd9bac758e730cbdf1422d568')
        files = {n: path/n for n in asset_files}
    for name, digest in asset_files.items(): r6.pinned(files[name], digest)
    return read_json(files['split-receipt.json'])


def verify_r80(path, *, bundle=False):
    return verify_versioned(path, R80_FILES, bundle=bundle)


def verify_r91(path, *, bundle=False):
    return verify_versioned(path, R91_FILES, bundle=bundle)


def extend_r80(base_name, archive):
    """Assemble only from the accepted immutable R6 set and fixed R80 delivery."""
    import io
    import zipfile
    r6.require(base_name != R80_SET, 'R80 cannot be its own baseline')
    verify_set(base_name)
    root = ROOT/'LexiconZone/Build'
    base = root/base_name
    raw = r6.pinned(archive, R80_ZIP_SHA)
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        expected = set(R80_FILES) | {'R80-delivery.json', 'README.txt'}
        r6.require(len(z.infolist()) == len(expected) and set(z.namelist()) == expected
                   and sum(i.file_size for i in z.infolist()) <= 32*1024*1024, 'Invalid R80 delivery members')
        data = {n: z.read(n) for n in R80_FILES}
    r6.require(all(r6.sha(data[n]) == digest for n, digest in R80_FILES.items()), 'R80 delivery member mismatch')
    def populate(work):
        for n, blob in data.items():
            dest = work/n
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(blob)
        for n in ('common-exclusion-pairs.tsv', 'reading-admission.tsv'):
            shutil.copyfile(base/n, work/n)
        verify_r80(work)
    new_directory(root/R80_SET, populate)


def read_r91_delivery(archive):
    """Read only the immutable R91 delivery; never stage or activate it."""
    import io
    import zipfile
    raw = r6.pinned(archive, R91_ZIP_SHA)
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        expected = set(R91_FILES) | {'R91-delivery.json', 'README.txt'}
        r6.require(len(z.infolist()) == len(expected) and set(z.namelist()) == expected
                   and sum(i.file_size for i in z.infolist()) <= 32*1024*1024, 'Invalid R91 delivery members')
        data = {n: z.read(n) for n in R91_FILES}
    r6.require(all(r6.sha(data[n]) == digest for n, digest in R91_FILES.items()), 'R91 delivery member mismatch')
    return data


def compiled_policy_rows(path, digest, count):
    """Extract only the pinned generated Swift literal, not decision reasons."""
    text = r6.pinned(path, digest, 65536).decode('utf-8')
    sections = text.split('"""')
    r6.require(len(sections) == 3, 'Invalid generated policy literal')
    rows = []
    for line in sections[1].splitlines():
        if not line.strip(): continue
        parts = line.strip().split(r'\t')
        r6.require(len(parts) == 2 and len(parts[0]) == 1 and parts[1]
                   and '-' not in parts[1], 'Invalid generated policy pair')
        rows.append(tuple(parts))
    r6.require(len(rows) == len(set(rows)) == count, 'Generated policy count mismatch')
    return rows


def preflight_r91(archive, exclusion_output=None):
    """Verify exact exclusions and compiled limited pairs without fabricating the ledger."""
    data = read_r91_delivery(archive)
    policy = ROOT/'Packages/SengenCore/Sources/ChihaneLexicon'
    excluded = compiled_policy_rows(policy/'SengenReadingExclusions.swift',
        'f22c1ce1daa0d25d7c38a5247a305fde8679a433d4c0282fc2c5604c0f32fbea', 96)
    limited = compiled_policy_rows(policy/'SengenReadingLearningAdmission.swift',
        '4121078c10920902a8899e52b3e0a5df04752e8cd9bac758e730cbdf1422d568', 47)
    restored = ('word\treading\n' + ''.join(w+'\t'+r+'\n' for w,r in excluded)).encode('utf-8')
    r6.require(r6.sha(restored) == r6.EXCLUSION, 'Recovered exclusion fingerprint mismatch')
    pairs, keys = r6.parse_typing(data['ChihaneLanguage.txtMap'])
    r6.require(len(pairs) == 241924 and len(keys) == 134752, 'R91 language counts mismatch')
    e,l = set(excluded),set(limited)
    r6.require(not e & l and not e & pairs.keys() and l <= pairs.keys(), 'R91 compiled admission disagreement')
    if exclusion_output is not None:
        r6.require(exclusion_output.parent.is_dir() and not exclusion_output.parent.is_symlink(), 'Invalid recovery parent')
        with exclusion_output.open('xb') as out:
            out.write(restored)
    return dict(scope='R91_PREFLIGHT_ONLY', archive_sha256=R91_ZIP_SHA,
        language_pairs=len(pairs), reading_keys=len(keys), excluded_absent=len(e),
        limited_present=len(l), exclusion_sha256=r6.EXCLUSION,
        exclusion_recovered_exact=True, original_ledger='NOT_VERIFIED',
        stage='NOT_RUN', runtime='NOT_RUN')


def extend_r91(base_name, archive):
    """Install no App; assemble a new immutable private set from pinned inputs."""
    r6.require(base_name in ('t2-split', R80_SET, 't1-r6-split'), 'R91 requires an original verified R6 or R80 set')
    root = ROOT/'LexiconZone/Build'
    base = root/base_name
    if base_name == 't1-r6-split':
        r6.require(root.is_dir() and not root.is_symlink() and not root.parent.is_symlink(), 'Invalid build asset root')
        r6.require(base.is_dir() and not base.is_symlink(), 'Missing or linked T1 R6 asset set')
        r6.verify_r6_directory(base)
    else:
        verify_set(base_name)
    data = read_r91_delivery(archive)
    def populate(work):
        for n, blob in data.items():
            dest = work/n
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(blob)
        for n in ('common-exclusion-pairs.tsv', 'reading-admission.tsv'):
            shutil.copyfile(base/n, work/n)
        verify_r91(work)
    new_directory(root/R91_SET, populate)


def ensure_r91(archive=None, base_name=None):
    """Reuse a verified immutable stage or create it once; never activate it."""
    root = ROOT/'LexiconZone/Build'
    r6.require(root.is_dir() and not root.is_symlink() and not root.parent.is_symlink(), 'Invalid build asset root')
    allowed = (R80_SET, 't2-split', 't1-r6-split')
    r6.require(base_name is None or base_name in allowed, 'Invalid R91 base selection')
    target = root/R91_SET
    if target.exists() or target.is_symlink():
        receipt = verify_set(R91_SET)
        return dict(scope='R91_STAGE_ONLY', action='reused_verified', asset_set=R91_SET,
                    receipt=receipt, runtime='NOT_RUN')
    r6.require(archive is not None, 'R91 delivery ZIP required to create a new stage')
    if base_name is None:
        base_name = next((name for name in allowed if (root/name).exists() or (root/name).is_symlink()), None)
    r6.require(base_name in allowed, 'No existing R6 or R80 stage; original admission ledger required')
    extend_r91(base_name, archive)
    return dict(scope='R91_STAGE_ONLY', action='created_verified', asset_set=R91_SET,
                base=base_name, receipt=verify_set(R91_SET), runtime='NOT_RUN')


# Owner-approved R103 recovery; distinct from the original R91 contract.
R91_RECOVERED_SET = 't2-split-r91-recovered'
RECOVERED_LEDGER_SHA = 'de08dc71d1ecdc0f267c670b87c6f0ae608d6c4806c865e00197553d2bab0b13'
RECOVERED_RECEIPT_SHA = '8d51abfbf066694579c36d21627ffdf18fad7df7d339adf9077294bbc7f37f8f'
RECOVERED_LEDGER_NAME = 'reading-admission-recovered.tsv'
RECOVERED_SCHEMA = 'sengen.t2.r91-recovered-assets.v1'
EXCLUSION_SOURCE_SHA = 'f22c1ce1daa0d25d7c38a5247a305fde8679a433d4c0282fc2c5604c0f32fbea'
LIMITED_SOURCE_SHA = '4121078c10920902a8899e52b3e0a5df04752e8cd9bac758e730cbdf1422d568'


def recovered_policy():
    policy = ROOT/'Packages/SengenCore/Sources/ChihaneLexicon'
    e = compiled_policy_rows(policy/'SengenReadingExclusions.swift', EXCLUSION_SOURCE_SHA, 96)
    l = compiled_policy_rows(policy/'SengenReadingLearningAdmission.swift', LIMITED_SOURCE_SHA, 47)
    r6.require(not set(e) & set(l), 'Recovered policy overlap')
    exclusion = ('word\treading\n' + ''.join(w+'\t'+r+'\n' for w,r in e)).encode('utf-8')
    r6.require(r6.sha(exclusion) == r6.EXCLUSION, 'Recovered exclusion mismatch')
    records = [(w,r,'excluded','原始逐筆理由未尋回；依固定 R6-A 編譯裁決恢復') for w,r in e]
    records += [(w,r,'admitted_limited','原始逐筆理由未尋回；依固定 R6-E 編譯裁決恢復') for w,r in l]
    records.sort(key=lambda x:(x[0].encode('utf-8'),x[1].encode('utf-8')))
    ledger = ('word\treading\tadmission\treason\n' + ''.join('\t'.join(x)+'\n' for x in records)).encode('utf-8')
    saved = r6.pinned(ROOT/'data/chihane/admission'/RECOVERED_LEDGER_NAME, RECOVERED_LEDGER_SHA, 65536)
    r6.require(ledger == saved and r6.sha(ledger) != r6.LEDGER, 'Recovered ledger differs from fixed compiled policy')
    return exclusion, ledger, set(e), set(l)


def recovered_receipt(original):
    r6.require(r6.sha(original) == R91_FILES['split-receipt.json'], 'Original R91 receipt mismatch')
    receipt = json.loads(original)
    receipt.update(schema=RECOVERED_SCHEMA, ledgerSha=RECOVERED_LEDGER_SHA,
        originalLedgerSha=r6.LEDGER, originalLedgerStatus='MISSING', originalReasonsRecovered=0,
        originalReceiptSha=R91_FILES['split-receipt.json'], exclusionSourceSha=EXCLUSION_SOURCE_SHA,
        limitedSourceSha=LIMITED_SOURCE_SHA)
    data = (json.dumps(receipt, sort_keys=True, indent=2)+'\n').encode('utf-8')
    r6.require(r6.sha(data) == RECOVERED_RECEIPT_SHA, 'Recovered receipt mismatch')
    return data


def verify_r91_recovered(path, *, bundle=False):
    files = dict(R91_FILES, **{'split-receipt.json': RECOVERED_RECEIPT_SHA})
    receipt = verify_versioned(path, files, bundle=bundle, recovered=True)
    if not bundle:
        exclusion, ledger, _, _ = recovered_policy()
        r6.require((path/'common-exclusion-pairs.tsv').read_bytes() == exclusion
                   and (path/RECOVERED_LEDGER_NAME).read_bytes() == ledger, 'Recovered stage policy mismatch')
    return receipt


def recover_r91(archive=None):
    """Explicit recovery lane: no R6/R80 base, no mutation of original sets."""
    root = ROOT/'LexiconZone/Build'
    r6.require(root.parent.is_dir() and not root.parent.is_symlink(), 'Invalid build asset parent')
    if not root.exists() and not root.is_symlink(): root.mkdir()
    r6.require(root.is_dir() and not root.is_symlink(), 'Invalid build asset root')
    target = root/R91_RECOVERED_SET
    if target.exists() or target.is_symlink():
        return dict(scope='R91_RECOVERED_STAGE_ONLY', action='reused_verified', asset_set=R91_RECOVERED_SET,
                    receipt=verify_r91_recovered(target), runtime='NOT_RUN')
    r6.require(archive is not None, 'Fixed R91 delivery ZIP required')
    data = read_r91_delivery(archive)
    exclusion, ledger, e, l = recovered_policy()
    pairs, keys = r6.parse_typing(data['ChihaneLanguage.txtMap'])
    r6.require(len(pairs) == 241924 and len(keys) == 134752 and not e & pairs.keys()
               and l <= pairs.keys(), 'R91 recovered admission disagreement')
    data['split-receipt.json'] = recovered_receipt(data['split-receipt.json'])
    def populate(work):
        for n, blob in data.items():
            dest = work/n
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(blob)
        (work/'common-exclusion-pairs.tsv').write_bytes(exclusion)
        (work/RECOVERED_LEDGER_NAME).write_bytes(ledger)
        verify_r91_recovered(work)
    new_directory(target, populate)
    return dict(scope='R91_RECOVERED_STAGE_ONLY', action='created_verified', asset_set=R91_RECOVERED_SET,
                receipt=verify_r91_recovered(target), runtime='NOT_RUN')


# Public metadata must be newly generated and pinned in reviewed source.
# A renamed private directory, a CLI argument or a boolean in a review
# archive does not authorize a public R91 build.
R91_PUBLIC_SET = 't2-split-r91-public'
R91_PUBLIC_SCHEMA = 'sengen.t2.r91-public-assets.v1'
R91_PUBLIC_APPROVAL = 'data/chihane/public-r91-release.json'
R91_PUBLIC_APPROVAL_PIN = '254c90df4de2b25eba59805d28da4ae131b6d3fc169f30e774d7b5ab3f8b4d3f'
R91_PUBLIC_METADATA = frozenset(('split-receipt.json', 'MOE/SengenIdiomsManifest.json',
                                 'MOE/SengenLexiconSources.json'))


def read_r91_public_approval(root, pin):
    """Structural validation; authority comes from the reviewed source pin."""
    r6.require(isinstance(pin, str) and re.fullmatch(r'[a-f0-9]{64}', pin)
               and pin != '0' * 64, 'No pinned public R91 approval in this source')
    path = root/R91_PUBLIC_APPROVAL
    r6.require(not any(x.is_symlink() for x in (path, *path.parents) if x == root or root in x.parents),
               'Linked public R91 approval path')
    rec = read_public_23_receipt(path, pin)
    r6.require(isinstance(rec, dict) and set(rec) == {
        'schema', 'asset_set', 'approved_scope', 'asset_files', 'source_archive_sha256',
        'source_rebuild_receipt_sha256'},
        'Invalid public R91 approval schema')
    r6.require(rec['schema'] == 'sengen.t2.r91-public-approval.v1'
               and rec['asset_set'] == R91_PUBLIC_SET
               and rec['approved_scope'] == 'PUBLIC_APP_AND_IDENTICAL_SOURCE_PACKAGE',
               'Public R91 approval scope does not cover both deliverables')
    def is_digest(v):
        return isinstance(v, str) and bool(re.fullmatch(r'[a-f0-9]{64}', v)) and v != '0'*64
    files = rec['asset_files']
    r6.require(isinstance(files, dict) and set(files) == set(R91_FILES)
               and all(is_digest(h) for h in files.values())
               and all(is_digest(rec[k]) for k in ('source_archive_sha256','source_rebuild_receipt_sha256')),
               'Incomplete public R91 input fingerprints')
    r6.require(all((h != R91_FILES[n]) if n in R91_PUBLIC_METADATA else (h == R91_FILES[n])
                   for n, h in files.items()), 'Public R91 rejects private metadata or changed fixed assets')
    return rec


def verify_r91_notice_only_revision(source, raw, proof, expected, archive_sha):
    """Reuse the fixed rebuild only for an exact notice-only archive revision."""
    import io
    import zipfile
    previous_archive_sha = 'd7c0b03f3a444a45e69ee1f3127b5b1ca59fe417e28414a3c60b36588ee3e7e9'
    previous_receipt_sha = '337c2afb89791dbc55caa79b4a45b0e674edfa6564015eccd3b999e2416aa9bc'
    manifest = 'PUBLIC-SOURCE.json'
    notice = 'notices/SENGEN-RELEASE-NOTICES.txt'
    fields = {'schema','status','archive_sha256','previous_archive_sha256',
              'previous_receipt_sha256','notice_sha256','changed_members',
              'unchanged_member_count','outputs','publication_authorized'}
    r6.require(set(proof) == fields and proof['status'] == 'REBUILD_INPUTS_BYTE_IDENTICAL'
               and proof['archive_sha256'] == archive_sha
               and proof['previous_archive_sha256'] == previous_archive_sha
               and proof['previous_receipt_sha256'] == previous_receipt_sha
               and proof['changed_members'] == [manifest, notice]
               and proof['outputs'] == expected and proof['publication_authorized'] is False,
               'Invalid R91 notice-only equivalence receipt')
    prior = read_public_23_receipt(source/'PriorCleanRebuild.json', previous_receipt_sha)
    r6.require(prior == {'schema':'sengen.t2.r91-public-clean-rebuild.v1',
                        'status':'REBUILT_FIXED_PAIR','archive_sha256':previous_archive_sha,
                        'external_build_inputs':0,'outputs':expected},
               'Original R91 rebuild receipt cannot be reused')
    original = r6.pinned(source/'PriorCorrespondingSource.zip', previous_archive_sha,
                         16*1024*1024)
    def members(data):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            entries = archive.infolist()
            names = [i.filename for i in entries]
            r6.require(len(names) == len(set(names)) == 42
                       and not any(i.is_dir() or i.file_size > 32*1024*1024 for i in entries)
                       and sum(i.file_size for i in entries) <= 64*1024*1024,
                       'Unexpected R91 source contents')
            return {name:archive.read(name) for name in names}
    a, b = members(original), members(raw)
    r6.require(a.keys() == b.keys() and sorted(k for k in a if a[k] != b[k]) == [manifest, notice]
               and type(proof['unchanged_member_count']) is int
               and proof['unchanged_member_count'] == len(a)-2,
               'R91 revision changed more than release notice metadata')
    old, new = json.loads(a[manifest]), json.loads(b[manifest])
    r6.require(isinstance(old, dict) and isinstance(new, dict)
               and old['files'][notice] == r6.sha(a[notice])
               and new['files'][notice] == r6.sha(b[notice]) == proof['notice_sha256']
               and new['distribution_authorized'] is False
               and new['publication_authority'] == 'SEPARATE_EXACT_ASSET_APPROVAL_REQUIRED',
               'R91 notice metadata does not match the archive')
    old['files'][notice] = new['files'][notice]
    old['publication_authority'] = new['publication_authority']
    r6.require(new == old, 'Unexpected R91 reproducible source metadata change')
    tracked = source.parents[2]/'docs/third-party/SENGEN-RELEASE-NOTICES.txt'
    r6.pinned(tracked, proof['notice_sha256'])
    return proof


def verify_public_r91_source_inputs(build_root, approval):
    """Bind the actual source archive and independent rebuild receipt to the approval."""
    import io
    import zipfile
    source = build_root/'r91-public-corresponding-source'
    r6.require(source.is_dir() and not source.is_symlink(), 'Missing or linked R91 public source inputs')
    raw = r6.pinned(source/'Sengen-R91-CorrespondingSource.zip', approval['source_archive_sha256'],
                    16*1024*1024)
    expected = {
        'R91-rebuilt.txtMap': R91_FILES['ChihaneLanguage.txtMap'],
        'rebuilt-functional/SengenFunctional.txtMap': R91_FILES['SengenFunctional.txtMap'],
    }
    rebuild = read_public_23_receipt(source/'CleanRebuild.json', approval['source_rebuild_receipt_sha256'])
    if isinstance(rebuild, dict) and rebuild.get('schema') == 'sengen.t2.r91-notice-only-equivalence.v1':
        try:
            verify_r91_notice_only_revision(source, raw, rebuild, expected, approval['source_archive_sha256'])
        except (zipfile.BadZipFile, KeyError, TypeError) as exc:
            raise ValueError('Invalid R91 notice-only source archive') from exc
    else:
        r6.require(isinstance(rebuild, dict) and set(rebuild) == {
            'schema', 'status', 'archive_sha256', 'external_build_inputs', 'outputs'},
            'Invalid public R91 independent rebuild receipt')
        r6.require(rebuild['schema'] == 'sengen.t2.r91-public-clean-rebuild.v1'
                   and rebuild['status'] == 'REBUILT_FIXED_PAIR'
                   and rebuild['archive_sha256'] == approval['source_archive_sha256']
                   and rebuild['outputs'] == expected
                   and type(rebuild['external_build_inputs']) is int
                   and rebuild['external_build_inputs'] == 0, 'Public R91 clean rebuild evidence does not bind to the approved archive')
    try:
        with zipfile.ZipFile(io.BytesIO(raw)) as z:
            names = set(z.namelist())
            r6.require('PUBLIC-SOURCE.json' in names and 'RELEASE-REVIEW.json' not in names,
                       'R91 review archives are not public corresponding-source packages')
            for name in ('MOE-Use-Statement.pdf', 'MOE-Idioms-Use-Statement.pdf'):
                key = 'notices/'+name
                r6.require(key in names and z.getinfo(key).file_size <= 1024*1024
                           and r6.sha(z.read(key)) == R91_FILES['MOE/'+name],
                           'Missing or changed full education ministry notice in the R91 source package')
    except (zipfile.BadZipFile, KeyError) as exc:
        raise ValueError('Invalid R91 public corresponding-source ZIP') from exc
    return rebuild


def verify_r91_public(path, root=ROOT, *, bundle=False, pin=R91_PUBLIC_APPROVAL_PIN):
    approved = read_r91_public_approval(root, pin)
    receipt = verify_versioned(path, approved['asset_files'], bundle=bundle)
    r6.require(receipt.get('schema') == R91_PUBLIC_SCHEMA
               and receipt.get('languageSha') == R91_FILES['ChihaneLanguage.txtMap']
               and receipt.get('functionalSha') == R91_FILES['SengenFunctional.txtMap']
               and receipt.get('idiomsManifestSha') == approved['asset_files']['MOE/SengenIdiomsManifest.json']
               and receipt.get('lexiconSourcesSha') == approved['asset_files']['MOE/SengenLexiconSources.json']
               and receipt.get('publicSourceArchiveSha') == approved['source_archive_sha256']
               and receipt.get('sourceRebuildReceiptSha') == approved['source_rebuild_receipt_sha256']
               and (receipt.get('languagePairs'), receipt.get('functionalGroups'),
                    receipt.get('removedPairs'), receipt.get('limitedPairs')) == (241924, 959, 96, 47),
               'Public R91 split receipt does not bind to the approved source and policy')
    return receipt


def verify_set(name, build_root=None):
    """Select an immutable assembled set by name, without mutating any active pointer."""
    r6.require(isinstance(name,str) and re.fullmatch(r't2-split(-[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})?',name), 'Invalid T2 asset set name')
    root = ROOT/'LexiconZone/Build' if build_root is None else build_root
    r6.require(root.is_dir() and not root.is_symlink() and not root.parent.is_symlink(), 'Invalid build asset root')
    path = root/name
    r6.require(path.is_dir() and not path.is_symlink(), 'Missing or linked T2 asset set')
    if name == R80_SET: return verify_r80(path)
    if name == R91_SET: return verify_r91(path)
    if name == R91_RECOVERED_SET: return verify_r91_recovered(path)
    if name == R91_PUBLIC_SET: return verify_r91_public(path, root.parent.parent)
    expected = set(LANGUAGE_FILES) | {'SengenFunctional.txtMap','MOE/SengenMOEManifest.json','split-receipt.json'}
    actual = set()
    for item in path.rglob('*'):
        r6.require(not item.is_symlink(), 'Linked T2 asset member')
        if item.is_file(): actual.add(item.relative_to(path).as_posix())
        else: r6.require(item == path/'MOE' and item.is_dir(), 'Unexpected T2 asset directory')
    r6.require(actual == expected, 'Unexpected assembled asset contents')
    return r6.verify_r6_directory(path)


def verify_bundle_set(name, resources, build_root=None):
    expected = verify_set(name,build_root)
    if name == R80_SET:
        actual = verify_r80(resources, bundle=True)
    elif name == R91_SET:
        actual = verify_r91(resources, bundle=True)
    elif name == R91_RECOVERED_SET:
        actual = verify_r91_recovered(resources, bundle=True)
    elif name == R91_PUBLIC_SET:
        root = ROOT if build_root is None else build_root.parent.parent
        actual = verify_r91_public(resources, root, bundle=True)
    else:
        r6.require(not any(item.name in R80_IDIOM_NAMES + R91_EXTRA_NAMES for item in resources.rglob('*')), 'Versioned resources in legacy bundle')
        actual = r6.verify_r6_directory(resources,bundle=True)
    r6.require(actual == expected, 'Packaged asset set differs from selected set')
    return actual


def r91_provider_fixture(output, archive=None):
    """Recover only the fixed R93 fixture; no asset stage or activation."""
    import io
    import zipfile
    if archive is None:
        archive = ROOT/'data/research/archives/Sengen-R93-Context-Reachability-Research.zip'
    raw = r6.pinned(archive, '6651c8f561ee51021c6722d23975cf2a2a8a735ba96454806d47296a74432d0a', 65536)
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        members = z.infolist()
        r6.require(len(members) == 8 and len({i.filename for i in members}) == 8
                   and sum(i.file_size for i in members) <= 1024*1024, 'Invalid R93 fixture archive')
        data = z.read('reach.json')
    r6.require(r6.sha(data) == '57f7f7922f9b305e367843bcabfa968d9c7d0bf0906b11aba0453c047ca56816', 'R93 fixture fingerprint mismatch')
    r6.require(output.parent.is_dir() and not output.parent.is_symlink(), 'Invalid fixture output parent')
    with output.open('xb') as out:
        out.write(data)
    return dict(scope='R91_PROVIDER_FIXTURE_ONLY', fixture_sha256=r6.sha(data), bytes=len(data))


def read_public_23_receipt(receipt, fingerprint):
    r6.require(re.fullmatch(r'[a-f0-9]{64}', fingerprint) and fingerprint != '0'*64,
               'Provide a fixed public 2.3.0 receipt SHA-256')

    def unique_object(pairs):
        record = {}
        for key, value in pairs:
            r6.require(key not in record, 'Duplicate public 2.3.0 receipt field')
            record[key] = value
        return record

    return json.loads(r6.pinned(receipt, fingerprint, 16384), object_pairs_hook=unique_object)


def verify_public_23_inputs(phase, receipt, fingerprint, *, root=ROOT):
    """Validate candidate identity and assets; no build or grant of release authority."""
    record = read_public_23_receipt(receipt, fingerprint)
    fields = {'schema', 'source_sha', 'build', 'after_build', 'asset_set',
              'language_sha256', 'functional_sha256', 'split_receipt_sha256'}
    r6.require(isinstance(record, dict) and set(record) == fields
               and record['schema'] == 'sengen.public-23.inputs.v1', 'Invalid public 2.3.0 input receipt')
    for name, pattern in (
        ('source_sha', r'[a-f0-9]{40}'),
        ('build', r'[1-9][0-9]{0,11}'),
        ('after_build', r'[1-9][0-9]{0,11}'),
        ('asset_set', r't2-split(-[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})?'),
        *((key, r'[a-f0-9]{64}') for key in ('language_sha256', 'functional_sha256', 'split_receipt_sha256')),
    ):
        value = record[name]
        r6.require(isinstance(value, str) and re.fullmatch(pattern, value) and set(value) != {'0'},
                   'Invalid public 2.3.0 receipt field: ' + name)
    r6.require(record['asset_set'] not in (R80_SET, R91_SET, R91_RECOVERED_SET),
               'Public 2.3.0 rejects private-only T2 asset sets')
    if record['asset_set'] == R91_PUBLIC_SET:
        read_r91_public_approval(root, R91_PUBLIC_APPROVAL_PIN)
    plist = root/'Release-Version.plist'
    r6.require(plist.is_file() and not plist.is_symlink(), 'Missing or linked Release-Version.plist')
    subprocess.run([sys.executable, str(root/'Scripts/check-sengen-version.py'), '--plist', str(plist),
                    '--require-public-23', '--after-build', record['after_build']],
                   cwd=root, check=True, stdout=subprocess.DEVNULL)
    with plist.open('rb') as version_file:
        metadata = plistlib.load(version_file)
        build = metadata['CFBundleVersion']
        version = metadata['CFBundleShortVersionString']
    r6.require(str(build) == record['build'], 'Public 2.3.0 receipt does not match the candidate build')
    git_env = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
    git_kwargs = dict(cwd=root, env=git_env, check=True, capture_output=True, text=True)
    top = subprocess.run(['git', 'rev-parse', '--show-toplevel'], **git_kwargs).stdout.strip()
    r6.require(top and Path(top).resolve() == root.resolve(), 'Public 2.3.0 requires its own Git checkout')
    head = subprocess.run(['git', 'rev-parse', '--verify', 'HEAD^{commit}'], **git_kwargs).stdout.strip()
    r6.require(head == record['source_sha'], 'Public 2.3.0 receipt does not match the checkout HEAD')
    # A clean diff is not sufficient when the index says not to examine
    # parts of the worktree (sparse checkout or assume-unchanged).
    tracked = subprocess.run(['git', 'ls-files', '-v', '-z', '--'],
                             cwd=root, env=git_env, check=True, capture_output=True).stdout
    r6.require(tracked and not any(row[:1] == b'S' or row[:1].islower()
                                   for row in tracked.split(b'\0') if row),
               'Public 2.3.0 requires a full tracked checkout; index skips tracked paths')
    clean = subprocess.run(['git', 'diff', '--quiet', 'HEAD', '--'], cwd=root, env=git_env)
    r6.require(clean.returncode == 0, 'Public 2.3.0 requires clean tracked source')

    # SwiftPM discovers additional files under source/plugin roots even when
    # they are ignored by Git. The separate split assets and scratch outputs
    # live outside these package inputs and have their own validation.
    extra = subprocess.run(
        ['git', 'ls-files', '--others', '-z', '--',
         'Sources', 'Packages', 'Plugins', 'Package.swift', 'Package.resolved',
         ':(glob)Package@swift-*.swift'],
        cwd=root, env=git_env, check=True, capture_output=True,
    )
    r6.require(not extra.stdout, 'Public 2.3.0 rejects untracked package inputs; use a clean release checkout')

    build_root = root/'LexiconZone/Build'
    if record['asset_set'] == R91_PUBLIC_SET:
        approval = read_r91_public_approval(root, R91_PUBLIC_APPROVAL_PIN)
        verify_public_r91_source_inputs(build_root, approval)
    verify_set(record['asset_set'], build_root)
    stage = build_root/record['asset_set']
    for field, filename in (
        ('language_sha256', 'ChihaneLanguage.txtMap'),
        ('functional_sha256', 'SengenFunctional.txtMap'),
        ('split_receipt_sha256', 'split-receipt.json'),
    ):
        r6.pinned(stage/filename, record[field])
    return {'scope': 'PUBLIC_23_INPUT_PREFLIGHT_ONLY', 'phase': phase, 'version': version,
            'source_sha': head, 'build': str(build), 'asset_set': record['asset_set'],
            'receipt_sha256': fingerprint, 'build_or_publish_authorized': False}


def public_23_file_digest(path):
    r6.require(stat.S_ISREG(path.lstat().st_mode),
               f'Unexpected or linked release file: {path}')
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def public_23_bundle_manifest(app):
    """Pin relative paths, directory layout, file bytes and executable bits."""
    r6.require(stat.S_ISDIR(app.lstat().st_mode), f'Expected an unlinked App directory: {app}')
    entries = {}

    def visit(directory):
        for path in directory.iterdir():
            relative = path.relative_to(app).as_posix()
            mode = path.lstat().st_mode
            if stat.S_ISDIR(mode):
                entries[relative] = ['directory']
                visit(path)
            elif stat.S_ISREG(mode):
                entries[relative] = ['file', mode & 0o111, public_23_file_digest(path)]
            else:
                raise ValueError(f'Unsupported entry in release bundle: {relative}')

    visit(app)
    return entries


def public_23_bundle_metadata(entries, app, inputs, identifier, executable, root):
    info = app/'Contents/Info.plist'
    required = ('Contents/Info.plist', 'Contents/MacOS/'+executable)
    r6.require(all(entries.get(name, ['missing'])[0] == 'file' for name in required)
               and entries[required[1]][1] and (app/required[1]).stat().st_size > 0,
               'Missing bundle metadata or executable')
    with info.open('rb') as stream:
        metadata = plistlib.load(stream)
    r6.require(isinstance(metadata, dict) and metadata.get('CFBundleIdentifier') == identifier
               and metadata.get('CFBundleExecutable') == executable
               and metadata.get('CFBundlePackageType') == 'APPL'
               and metadata.get('CFBundleShortVersionString') == inputs.get('version', '2.3.0')
               and metadata.get('CFBundleVersion') == inputs['build']
               and not {'SengenStageVersion', 'SengenBuildChannel'}.intersection(metadata),
               'Public 2.3.0 bundle identity, build or lane mismatch')
    subprocess.run([sys.executable, str(root/'Scripts/check-sengen-version.py'), '--plist', str(info),
                    '--verify-module-versions'], cwd=root, check=True, stdout=subprocess.DEVNULL)
    return metadata


PUBLIC_23_RELAY_BUNDLE = 'Contents/Resources/SengenMacOS_SengenMacOS.bundle'
PUBLIC_23_RELAY_TRACKED = ('ChihaneBrand.webp', 'SengenBrand.png', 'YukibaBrand.webp', 'convdict.stringmap')
PUBLIC_23_EMPTY_TEMPLATES = ('template-associatedPhrases-cht.txt', 'template-associatedPhrases-chs.txt')


def verify_public_23_lexicon_relay(entries, asset_set, root):
    """Close the SwiftPM lexicon relay, not the entire App rights inventory."""
    base = PUBLIC_23_RELAY_BUNDLE
    r6.require(entries.get(base) == ['directory'], 'Missing canonical public 2.3.0 lexicon relay bundle')
    names = {Path(name).name for name in LANGUAGE_FILES if name.startswith('MOE/')}
    names.update(('ChihaneLanguage.txtMap', 'SengenFunctional.txtMap',
                  'SengenMOEManifest.json', 'split-receipt.json', *PUBLIC_23_EMPTY_TEMPLATES))
    if asset_set in (R80_SET, R91_SET, R91_RECOVERED_SET, R91_PUBLIC_SET):
        names.update(R80_IDIOM_NAMES)
    if asset_set in (R91_SET, R91_RECOVERED_SET, R91_PUBLIC_SET):
        names.update(R91_EXTRA_NAMES)
    expected = names | set(PUBLIC_23_RELAY_TRACKED)
    prefix = base+'/Contents/Resources' if entries.get(base+'/Contents/Resources') == ['directory'] else base
    file_paths = {prefix+'/'+name for name in expected}
    metadata, optional_dirs = public_23_metadata_paths(base)
    for path, entry in entries.items():
        if path.startswith(base+'/'):
            r6.require((entry[0] == 'file' and (path in file_paths or path in metadata))
                       or (entry[0] == 'directory' and path in optional_dirs),
                       'Unexpected lexicon relay resource: '+path)
        elif path.startswith('Contents/Resources/') and Path(path).name in names:
            raise ValueError('Duplicate or relocated public lexicon resource: '+path)
    r6.require(file_paths <= entries.keys(), 'Missing required lexicon relay resources')
    expected_empty = hashlib.sha256(b'').hexdigest()
    for name in PUBLIC_23_EMPTY_TEMPLATES:
        r6.require(entries[prefix+'/'+name][2] == expected_empty, 'Nonempty lexicon association template: '+name)
    tracked = root/'Packages/SengenMacOS/Sources/SengenMacOS/Resources'
    for name in PUBLIC_23_RELAY_TRACKED:
        r6.require(entries[prefix+'/'+name][2] == public_23_file_digest(tracked/name),
                   'Lexicon relay resource differs from tracked input: '+name)


PUBLIC_23_BPMFVS_BUNDLE = 'Contents/Resources/SengenCore_BPMFVS.bundle'
PUBLIC_23_KEYLAYOUT_BUNDLE = 'Contents/Resources/vChewingKeyLayout.bundle'
PUBLIC_23_BPMFVS_INPUT = 'Packages/SengenCore/Sources/BPMFVS/Resources/phonic_table_Z.txt'


def public_23_metadata_paths(base):
    return (
        {base+'/Info.plist', base+'/Contents/Info.plist',
         base+'/_CodeSignature/CodeResources', base+'/Contents/_CodeSignature/CodeResources'},
        {base+'/Contents', base+'/Contents/Resources', base+'/_CodeSignature', base+'/Contents/_CodeSignature'},
    )


def verify_public_23_runtime_bundles(entries, root):
    """Reject stray SwiftPM test/research bundles and pin the two non-relay bundles."""
    permitted = {PUBLIC_23_RELAY_BUNDLE, PUBLIC_23_BPMFVS_BUNDLE, PUBLIC_23_KEYLAYOUT_BUNDLE}
    found = {path for path in entries if path.casefold().endswith(('.bundle', '.resources'))}
    r6.require(found == permitted and all(entries[path] == ['directory'] for path in permitted),
               f'Public 2.3.0 resource bundles differ: extra={sorted(found-permitted)}, missing={sorted(permitted-found)}')
    for path in entries:
        name = Path(path).name.casefold()
        r6.require(not name.endswith(('.mlmodel', '.mlmodelc', '.mlpackage'))
                   and name not in {'local.json', 'fiction.json', 'sengentinyvocabulary.json',
                                    'sengenp4model.json', 'sengenp4homacontext.json', 'sengencollocationweights.json'}
                   and not name.startswith(('sengenmacbert', 'sengentinyresearch'))
                   and 'compact-fiction' not in name, 'Research model resource is not a product input: '+path)

    base = PUBLIC_23_BPMFVS_BUNDLE
    metadata, dirs = public_23_metadata_paths(base)
    prefix = base+'/Contents/Resources' if entries.get(base+'/Contents/Resources') == ['directory'] else base
    table = prefix+'/phonic_table_Z.txt'
    for path, entry in entries.items():
        if path.startswith(base+'/'):
            r6.require((entry[0] == 'file' and (path == table or path in metadata))
                       or (entry[0] == 'directory' and path in dirs), 'Unexpected BPMFVS resource: '+path)
        elif Path(path).name == 'phonic_table_Z.txt':
            raise ValueError('Duplicate or relocated BPMFVS table: '+path)
    r6.require(entries.get(table, ['missing'])[0] == 'file'
               and entries[table][2] == public_23_file_digest(root/PUBLIC_23_BPMFVS_INPUT),
               'BPMFVS table differs from tracked input')

    base = PUBLIC_23_KEYLAYOUT_BUNDLE
    # BundleApps copies the tracked keylayout tree; signing metadata is checked
    # separately by macOS codesign, not treated as tracked runtime data.
    source = root/'Sources/SengenIME_macOS/Resources/vChewingKeyLayout.bundle'
    expected = {base+'/'+path: item for path, item in public_23_bundle_manifest(source).items()}
    signing_dirs = {base+'/_CodeSignature', base+'/Contents/_CodeSignature'}
    actual = {}
    for path, entry in entries.items():
        if path.startswith(base+'/'):
            if path in signing_dirs and entry == ['directory']:
                continue
            if path in {parent+'/CodeResources' for parent in signing_dirs} and entry[0] == 'file':
                continue
            actual[path] = entry
    r6.require(actual == expected, 'Keylayout bundle differs from tracked inputs')


# Keep this owner-reviewed input pin aligned with the legacy/private shell
# entrance; a regression checks both before testing the extracted package.
PUBLIC_23_TUTORIAL_SHA256 = '9571448eee0f8926d9cfe911ac7049f2e86adba5d0388ef0e37d1acb5e447d98'
PUBLIC_23_NOTICE_DIR = 'Contents/Resources/ThirdPartyNotices'
PUBLIC_23_NOTICE_FILES = {
    'LICENSE.txt': 'LICENSE.txt',
    'AUTHORS': 'AUTHORS',
    'docs/third-party/upstream/COPYING': 'COPYING',
    'docs/third-party/UPSTREAM_SNAPSHOT.md': 'UPSTREAM_SNAPSHOT.md',
    'docs/third-party/SENGEN-RELEASE-NOTICES.txt': 'SENGEN-RELEASE-NOTICES.txt',
    'Packages/SengenCore/LICENSE': 'LibVanguard-LICENSE',
    'Packages/SengenCore/Deps/VanguardSwiftExtension/LICENSE': 'VanguardSwiftExtension-LICENSE',
    'Packages/Hotenka/LICENSE': 'Hotenka-LICENSE',
    'Sources/SengenIME_macOS/Resources/MenuIcons/PROVENANCE.md': 'MenuIcons-PROVENANCE.md',
}
PUBLIC_23_NOTICE_TREES = {
    'Packages/SengenCore/LICENSES': 'LibVanguard',
    'docs/third-party/licenses': 'licenses',
    'docs/third-party/VanguardLexicon': 'VanguardLexicon',
}


def public_23_notice_manifest(source_sha, root):
    """Read shipped notice content from the pinned Git commit, not the working tree."""
    r6.require(re.fullmatch(r'[a-f0-9]{40}', source_sha), 'Invalid release notices source commit')
    git_env = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
    git = dict(cwd=root, env=git_env, check=True, capture_output=True)
    listing = subprocess.run(
        ['git', '--no-replace-objects', 'ls-tree', '-r', '-l', '-z', source_sha, '--',
         *PUBLIC_23_NOTICE_FILES, *PUBLIC_23_NOTICE_TREES],
        **git,
    ).stdout
    result, seen, populated = {}, set(), set()
    rows = [row for row in listing.split(b'\0') if row]
    r6.require(len(rows) <= 128, 'Too many tracked release notices')
    for row in rows:
        header, path_value = row.split(b'\t', 1)
        mode, kind, oid, size = header.decode('ascii').split()
        name = path_value.decode('utf-8')
        target = PUBLIC_23_NOTICE_FILES.get(name)
        if target is None:
            for prefix, output in PUBLIC_23_NOTICE_TREES.items():
                if name.startswith(prefix+'/'):
                    target = output+'/'+name[len(prefix)+1:]
                    populated.add(prefix)
                    break
        r6.require(target and target not in result and kind == 'blob' and mode in ('100644', '100755'),
                   'Unexpected tracked release notices entry: '+name)
        r6.require(size.isascii() and size.isdecimal() and 0 < int(size) <= 1024*1024,
                   'Empty or oversized tracked release notices entry: '+name)
        content = subprocess.run(['git', '--no-replace-objects', 'cat-file', 'blob', oid], **git).stdout
        r6.require(len(content) == int(size), 'Unexpected tracked release notices size: '+name)
        result[target] = hashlib.sha256(content).hexdigest()
        seen.add(name)
    r6.require(set(PUBLIC_23_NOTICE_FILES) <= seen and populated == set(PUBLIC_23_NOTICE_TREES),
               'Missing tracked release notices inputs')
    return result


def verify_public_23_notices(entries, notices, *, setup):
    base = PUBLIC_23_NOTICE_DIR
    expected = {base: ['directory']}
    for name, digest in notices.items():
        if name == 'LICENSE.txt' and not setup:
            expected['Contents/Resources/LICENSE.txt'] = ['file', digest]
            continue
        full = base+'/'+name
        expected[full] = ['file', digest]
        parent = str(Path(full).parent)
        while parent != base:
            expected[parent] = ['directory']
            parent = str(Path(parent).parent)
    actual = {}
    for path, value in entries.items():
        if path in ('Contents/Resources/LICENSE.txt', base) or path.startswith(base+'/'):
            actual[path] = ['file', value[2]] if value[0] == 'file' else value
    differing = sorted(path for path in actual.keys() | expected.keys() if actual.get(path) != expected.get(path))
    r6.require(not differing, 'Public 2.3.0 release notices differ from pinned source: '+', '.join(differing[:8]))


def public_23_app_record(app, inputs, root, *, notices=None):
    r6.require(app.name == 'Sengen.app', 'Expected the exact Sengen.app name')
    entries = public_23_bundle_manifest(app)
    public_23_bundle_metadata(entries, app, inputs, 'dev.yorkson99.inputmethod.Sengen', 'Sengen', root)
    verify_public_23_runtime_bundles(entries, root)
    verify_public_23_lexicon_relay(entries, inputs['asset_set'], root)
    if notices is None:
        notices = public_23_notice_manifest(inputs['source_sha'], root)
    verify_public_23_notices(entries, notices, setup=False)
    verify_bundle_set(inputs['asset_set'], app/'Contents/Resources', root/'LexiconZone/Build')
    executable_sha = entries['Contents/MacOS/Sengen'][2]
    manifest = json.dumps(entries, sort_keys=True, ensure_ascii=True, separators=(',', ':')).encode('ascii')
    return {'schema': 'sengen.public-23.app.v1', 'source_sha': inputs['source_sha'],
            'input_receipt_sha256': inputs['receipt_sha256'], 'build': inputs['build'],
            'asset_set': inputs['asset_set'], 'executable_sha256': executable_sha,
            'bundle_manifest_sha256': hashlib.sha256(manifest).hexdigest()}


def record_public_23_app(receipt, fingerprint, app, *, root=ROOT):
    inputs = verify_public_23_inputs('app', receipt, fingerprint, root=root)
    return public_23_app_record(app, inputs, root)


def verify_public_23_payloads(receipt, fingerprint, app_receipt, app_fingerprint,
                              setup, personal_app, native_app, *, root=ROOT):
    inputs = verify_public_23_inputs('setup', receipt, fingerprint, root=root)
    expected = read_public_23_receipt(app_receipt, app_fingerprint)
    r6.require(personal_app.resolve() != native_app.resolve(), 'Expected two independently extracted App paths')
    notices = public_23_notice_manifest(inputs['source_sha'], root)
    for app in (personal_app, native_app):
        r6.require(public_23_app_record(app, inputs, root, notices=notices) == expected,
                   f'Extracted App differs from pinned candidate: {app}')
    r6.require(setup.name == 'SengenSetup.app', 'Expected the exact SengenSetup.app name')
    entries = public_23_bundle_manifest(setup)
    verify_public_23_notices(entries, notices, setup=True)
    metadata = public_23_bundle_metadata(entries, setup, inputs, 'dev.yorkson99.Sengen.Setup',
                                         'SengenSetup', root)
    r6.require(metadata.get('SengenAppSHA256') == expected['executable_sha256'],
               'Setup App SHA-256 differs from pinned candidate')
    for key, name in (('SengenPayloadSHA256', 'SengenPayload.zip'), ('SengenPackageSHA256', 'Sengen.pkg')):
        relative = 'Contents/Resources/'+name
        entry = entries.get(relative)
        r6.require(entry and entry[0] == 'file' and (setup/relative).stat().st_size > 0
                   and metadata.get(key) == entry[2], 'Setup embedded archive mismatch: '+name)
    tutorial = entries.get('Contents/Resources/SengenActivationTutorial.mp4')
    r6.require(tutorial and tutorial[0] == 'file' and tutorial[2] == PUBLIC_23_TUTORIAL_SHA256
               and metadata.get('SengenTutorialSHA256') == PUBLIC_23_TUTORIAL_SHA256,
               'Setup activation tutorial missing or differs from the approved SHA-256')
    return {'scope': 'PUBLIC_23_EXTRACTED_PAYLOAD_PARITY_ONLY', 'source_sha': inputs['source_sha'],
            'build': inputs['build'], 'input_receipt_sha256': fingerprint,
            'app_receipt_sha256': app_fingerprint, 'executable_sha256': expected['executable_sha256'],
            'bundle_manifest_sha256': expected['bundle_manifest_sha256'],
            'activation_tutorial_sha256': tutorial[2],
            'build_or_publish_authorized': False}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    sub=p.add_subparsers(dest='command',required=True)
    f=sub.add_parser('functional'); f.add_argument('output',type=Path)
    l=sub.add_parser('language'); l.add_argument('output',type=Path)
    for name in ('owner','learning','moe-archive','moe-license'): l.add_argument('--'+name,type=Path,required=True)
    a=sub.add_parser('assemble'); a.add_argument('output',type=Path); a.add_argument('--language',type=Path,required=True); a.add_argument('--functional',type=Path,required=True)
    v=sub.add_parser('verify'); v.add_argument('kind',choices=('language','functional')); v.add_argument('path',type=Path)
    s=sub.add_parser('verify-set'); s.add_argument('name')
    bs=sub.add_parser('verify-bundle-set'); bs.add_argument('name'); bs.add_argument('resources',type=Path)
    e=sub.add_parser('extend-r80'); e.add_argument('--base', required=True); e.add_argument('--archive', type=Path, required=True)
    e91=sub.add_parser('extend-r91'); e91.add_argument('--base', required=True); e91.add_argument('--archive', type=Path, required=True)
    pf=sub.add_parser('preflight-r91'); pf.add_argument('--archive', type=Path, required=True); pf.add_argument('--exclusion-output', type=Path)
    rf=sub.add_parser('r91-provider-fixture'); rf.add_argument('output',type=Path)
    er=sub.add_parser('ensure-r91'); er.add_argument('--archive',type=Path); er.add_argument('--base',choices=(R80_SET,'t2-split','t1-r6-split'))
    rr=sub.add_parser('recover-r91'); rr.add_argument('--archive',type=Path)
    p23=sub.add_parser('verify-public-23-inputs')
    p23.add_argument('phase', choices=('app', 'setup'))
    p23.add_argument('receipt', type=Path)
    p23.add_argument('receipt_sha256')
    app23=sub.add_parser('record-public-23-app')
    pay23=sub.add_parser('verify-public-23-payloads')
    for command in (app23, pay23):
        command.add_argument('receipt', type=Path)
        command.add_argument('receipt_sha256')
    app23.add_argument('app', type=Path)
    pay23.add_argument('app_receipt', type=Path)
    pay23.add_argument('app_receipt_sha256')
    for name in ('setup', 'personal_app', 'native_app'):
        pay23.add_argument(name, type=Path)
    args=p.parse_args()
    if args.command in ('verify-public-23-inputs', 'record-public-23-app', 'verify-public-23-payloads'):
        try:
            if args.command=='verify-public-23-inputs':
                result = verify_public_23_inputs(args.phase, args.receipt, args.receipt_sha256)
            elif args.command=='record-public-23-app':
                result = record_public_23_app(args.receipt, args.receipt_sha256, args.app)
            else:
                result = verify_public_23_payloads(args.receipt, args.receipt_sha256, args.app_receipt,
                                                   args.app_receipt_sha256, args.setup, args.personal_app,
                                                   args.native_app)
            print(json.dumps(result, indent=2))
        except (OSError, ValueError, subprocess.CalledProcessError, plistlib.InvalidFileException) as exc:
            label = 'INPUT_INVALID' if args.command=='verify-public-23-inputs' else 'PAYLOAD_INVALID'
            p.exit(1, f'PUBLIC_23_{label}: {exc}\n')
    elif args.command=='recover-r91': print(json.dumps(recover_r91(args.archive),indent=2))
    elif args.command=='ensure-r91': print(json.dumps(ensure_r91(args.archive,args.base),indent=2))
    elif args.command=='r91-provider-fixture': print(json.dumps(r91_provider_fixture(args.output),indent=2))
    elif args.command=='preflight-r91': print(json.dumps(preflight_r91(args.archive,args.exclusion_output),indent=2))
    elif args.command=='extend-r91': extend_r91(args.base,args.archive)
    elif args.command=='extend-r80': extend_r80(args.base,args.archive)
    elif args.command=='functional': stage_functional(args.output)
    elif args.command=='language': stage_language(args.output,args.owner,args.learning,args.moe_archive,args.moe_license)
    elif args.command=='assemble': assemble(args.output,args.language,args.functional)
    elif args.command=='verify-set': print(json.dumps(verify_set(args.name),indent=2))
    elif args.command=='verify-bundle-set': print(json.dumps(verify_bundle_set(args.name,args.resources),indent=2))
    else: print(json.dumps(verify_independent(args.path,args.kind),indent=2))


if __name__ == '__main__': main()
