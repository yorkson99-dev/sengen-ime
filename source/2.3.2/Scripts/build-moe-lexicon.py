#!/usr/bin/env python3
"""Build an offline MOE index without modifying original entries. Standard library only."""
from __future__ import annotations
import argparse, collections, hashlib, io, json, re, unicodedata, zipfile
from pathlib import Path
import xml.etree.ElementTree as ET

VERSION = '2014_20260929'
ZIP_SHA = '5bab99dac44ad7a6ccdcf481e770e8aca05ede7445c4cc25b8199e0e5df64cf2'
LICENSE_SHA = '0bb35da2444915b3b747e57b0b5833698b54dc439edb0e3b2873bef74bb259b6'
NS = {'x': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
BPMF = set('ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦ')
TONES = set('ˊˇˋ˙')

def digest(data): return hashlib.sha256(data).hexdigest()

def normalize_reading(raw: str, count: int):
    keys = raw.split()
    if len(keys) != count: return None
    result = []
    for key in keys:
        # Index notation only: MOE's leading neutral-tone dot equals the engine's trailing dot.
        if key.startswith('˙'): key = key[1:] + '˙'
        tail = key[-1:] if key[-1:] in TONES else ''
        stem = key[:-1] if tail else key
        if not stem or not all(c in BPMF for c in stem): return None
        result.append(key)
    return '-'.join(result)

def eligible_word(word):
    return 1 <= len(word) <= 10 and all(unicodedata.name(c, '').startswith(
        ('CJK UNIFIED IDEOGRAPH', 'CJK COMPATIBILITY IDEOGRAPH')) for c in word)

def read_xlsx(blob):
    with zipfile.ZipFile(io.BytesIO(blob)) as z:
        if sum(i.file_size for i in z.infolist()) > 100_000_000: raise ValueError('XLSX exceeds limit')
        shared = ET.fromstring(z.read('xl/sharedStrings.xml'))
        strings = [''.join(t.text or '' for t in si.iter() if t.tag.endswith('}t')) for si in shared]
        data = ET.fromstring(z.read('xl/worksheets/sheet1.xml'))
        for row in data.findall('x:sheetData/x:row', NS):
            cells = {}
            for c in row.findall('x:c', NS):
                col = re.sub(r'\d+', '', c.attrib['r'])
                v = c.find('x:v', NS)
                text = v.text or '' if v is not None else ''
                cells[col] = strings[int(text)] if c.attrib.get('t') == 's' and text else text
            yield int(row.attrib['r']), cells

def parse_factory(text):
    lines = text.splitlines()
    begin = lines.index('#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES') + 1
    end = lines.index('#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP')
    values = lines[begin:end]
    pairs = set()
    for line in lines[end + 1:]:
        fields = line.split('\t')
        if len(fields) != 3: continue
        key, offset, count = fields
        if key.startswith('_'): continue
        for value in values[int(offset):int(offset) + int(count)]:
            parts = value.split('\t')
            # Unigram main-lexicon rows; do not count contextual-only or extended-CNS rows as coverage.
            if len(parts) == 3 and parts[0].startswith('@') and parts[2] != '\x07':
                pairs.add((parts[2], key))
    return pairs

def load_admission(path, expected_sha, factory_bytes, factory_sha):
    """Explicit private build input; never infer a policy from a missing file."""
    if not re.fullmatch(r'[0-9a-f]{64}', expected_sha or '') or not re.fullmatch(r'[0-9a-f]{64}', factory_sha or ''):
        raise ValueError('Admission and factory SHA-256 are required')
    if digest(factory_bytes) != factory_sha:
        raise ValueError('Admission factory checksum mismatch')
    with path.open('rb') as f:
        raw = f.read(64 * 1024 + 1)
    if len(raw) > 64 * 1024 or digest(raw) != expected_sha:
        raise ValueError('Admission checksum mismatch or size limit exceeded')
    text = raw.decode('utf-8')
    if not text.endswith('\n') or '\r' in text:
        raise ValueError('Noncanonical admission input')
    lines = text[:-1].split('\n')
    if lines[0] != 'word\treading' or len(lines) < 2:
        raise ValueError('Invalid admission header or empty policy')
    blocked = set()
    for line in lines[1:]:
        fields = line.split('\t')
        if len(fields) != 2:
            raise ValueError('Invalid admission row')
        word, reading = fields
        if len(word) != 1 or not eligible_word(word) or normalize_reading(reading, 1) != reading:
            raise ValueError('Admission requires exact canonical single-character reading')
        if (word, reading) in blocked:
            raise ValueError('Duplicate admission row')
        blocked.add((word, reading))
    return blocked


def admitted_missing(pairs, existing, blocked):
    """Never hide a mismatched main asset or filter a complete multi-character word."""
    if existing & blocked:
        raise ValueError('Excluded admission pair still present in factory')
    return sorted(set(pairs) - existing - blocked, key=lambda p: (p[1], p[0]))


def build(archive, license_file, factory_file, output, *, admission=None, admission_sha=None, factory_sha=None):
    original = archive.read_bytes()
    license_bytes = license_file.read_bytes()
    if digest(original) != ZIP_SHA or digest(license_bytes) != LICENSE_SHA:
        raise ValueError('Official source or license checksum mismatch; no output generated')
    with zipfile.ZipFile(io.BytesIO(original)) as z:
        expected = f'dict_concised_{VERSION}.xlsx'
        if z.namelist() != [expected]: raise ValueError('Unexpected source archive layout')
        xlsx = z.read(expected)
    raw_factory = factory_file.read_bytes()
    existing = parse_factory(raw_factory.decode('utf-8'))
    blocked = set()
    if any(x is not None for x in (admission, admission_sha, factory_sha)):
        if admission is None or admission_sha is None or factory_sha is None:
            raise ValueError('Admission path and both SHA-256 values are required')
        blocked = load_admission(admission, admission_sha, raw_factory, factory_sha)
        if existing & blocked:
            raise ValueError('Excluded admission pair still present in factory')
    existing_words = {w for w, _ in existing}
    reviewed, pairs, excluded = [], {}, collections.Counter()
    rows = 0
    for row, cells in read_xlsx(xlsx):
        if row == 1:
            if cells.get('A') != '字詞名' or cells.get('G') != '注音一式': raise ValueError('Unexpected MOE columns')
            continue
        rows += 1
        word = cells.get('A', '')
        for column in ['G', 'I']:
            raw = cells.get(column, '')
            if not raw.strip(): continue
            reason = None
            if not eligible_word(word): reason = 'unsupported_word_or_length'
            reading = normalize_reading(raw, len(word)) if reason is None else None
            if reading is None and reason is None: reason = 'syllable_or_notation_review'
            if reason:
                reviewed.append([str(row), column, word, raw.replace('\n', ' '), reason])
                excluded[reason] += 1
                continue
            pairs.setdefault((word, reading), (row, column, cells.get('B', ''), raw))
    missing = admitted_missing(pairs, existing, blocked)
    output.mkdir(parents=True, exist_ok=True)
    payload = ''.join(f'{reading}\t{word}\n' for word, reading in missing).encode('utf-8')
    (output/'SengenMOEIndex.tsv').write_bytes(payload)
    with (output/'audit.tsv').open('w', encoding='utf-8') as f:
        f.write('row\tcolumn\tentry_id\tword\traw_reading\tindex_reading\tstatus\n')
        for (word, reading), (row, col, entry_id, raw) in sorted(pairs.items()):
            status = 'excluded_admission' if (word, reading) in blocked else (
                'already_in_factory' if (word, reading) in existing else ('new_reading' if word in existing_words else 'new_word'))
            f.write('\t'.join(map(str, [row, col, entry_id, word, raw, reading, status]))+'\n')
    (output/'needs-review.tsv').write_text('row\tcolumn\tword\traw_reading\treason\n'+''.join('\t'.join(r)+'\n' for r in reviewed), encoding='utf-8')
    manifest = dict(source='中華民國教育部《國語辭典簡編本》', version=VERSION,
        source_url=f'https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/download/dict_concised_{VERSION}.zip',
        license='CC BY-ND 3.0 TW with MOE additional statement',
        license_url='https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/conciseddict_10312.pdf',
        source_sha256=digest(original), xlsx_sha256=digest(xlsx), license_sha256=digest(license_bytes),
        factory_sha256=digest(raw_factory), index_sha256=digest(payload), rows=rows,
        eligible_pairs=len(pairs), already_in_factory=len(set(pairs)&existing), added_pairs=len(missing),
        new_words=len({w for w, _ in missing if w not in existing_words}),
        additional_reading_pairs=sum(w in existing_words for w, _ in missing),
        review_items=len(reviewed), excluded=dict(excluded), index_bytes=len(payload),
        score=-10.0, source_content_modified=False, neural_enabled=False)
    if admission is not None:
        manifest['admission'] = dict(policy_sha256=admission_sha, factory_sha256=factory_sha,
            blocked_single_pairs=len(blocked), blocked_source_pairs=len(set(pairs) & blocked),
            admitted_source_pairs=len(set(pairs) - blocked))
    (output/'SengenMOEManifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    # Source ZIP and full official use statement remain byte-for-byte intact for provenance/redistribution.
    (output/f'dict_concised_{VERSION}.zip').write_bytes(original)
    (output/'MOE-Use-Statement.pdf').write_bytes(license_bytes)
    return manifest

if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--archive', type=Path, required=True)
    p.add_argument('--license', type=Path, required=True)
    p.add_argument('--factory', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--admission', type=Path, help='Explicit private single-character exclusion TSV')
    p.add_argument('--admission-sha256', help='Fixed SHA-256 of the exclusion TSV')
    p.add_argument('--factory-sha256', help='Fixed SHA-256 of the already-cleaned language asset')
    a = p.parse_args()
    print(json.dumps(build(a.archive, a.license, a.factory, a.output,
        admission=a.admission, admission_sha=a.admission_sha256, factory_sha=a.factory_sha256), ensure_ascii=False, indent=2))
