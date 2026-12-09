#!/usr/bin/env python3
"""Verify the frozen Chihane functional groups in a source or packaged TextMap."""
import argparse
from collections import Counter
from hashlib import sha256
from pathlib import Path

ASSET = (Path(__file__).resolve().parents[1] /
         "data/chihane/functional/vanguard-4.9.2.tsv")
ASSET_SHA = "85260949a6ba8912c33ca79dff5caf0bfdf7351fa396c72fb5b1daab41555b49"
EXPECTED_COUNTS = {4: 223, 9: 728, 10: 8}
EXPECTED_WEIGHTS = {4: "0", 9: "-13", 10: "-1"}
FUNCTION_TYPES = {4, 8, 9, 10}
HEADER = "#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER\n"
VALUES = "#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES\n"
KEYS = "#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP\n"


def check(path: Path) -> dict:
    asset = ASSET.read_bytes()
    if sha256(asset).hexdigest() != ASSET_SHA:
        raise ValueError("Frozen functional asset fingerprint mismatch")
    expected = {}
    for line in asset.decode().split("\n"):
        if not line:
            continue
        key, kind, candidates = line.split("\t")
        identity = key, int(kind[1:])
        if identity in expected or not candidates:
            raise ValueError(f"Duplicate group or empty candidates: {identity!r}")
        expected[identity] = candidates
    counts = Counter(kind for _, kind in expected)
    if counts != EXPECTED_COUNTS:
        raise ValueError(f"Unexpected source group counts: {counts}")
    if any((f"_letter_{letter}", 4) not in expected for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ"):
        raise ValueError("Incomplete Shift-letter alphabet")

    content = path.read_bytes().decode()
    if not content.startswith(HEADER):
        raise ValueError("Missing TextMap header")
    header, body = content.removeprefix(HEADER).split(VALUES)
    values, keys = body.split(KEYS)
    rows = values.removesuffix("\n").split("\n")
    key_rows = keys.removesuffix("\n").split("\n")
    fields = {}
    for line in header.split("\n"):
        if line:
            field, value = line.split("\t")
            if field in fields:
                raise ValueError(f"Duplicate metadata field: {field}")
            fields[field] = value
    if (fields.get("TYPE") != "TYPING" or int(fields["ENTRY_COUNT"]) != len(rows)
            or int(fields["KEY_COUNT"]) != len(key_rows)):
        raise ValueError("Invalid TextMap format or row counts")
    for kind, weight in EXPECTED_WEIGHTS.items():
        if fields.get(f"DEFAULT_PROB_{kind}") != weight:
            raise ValueError(f"Incorrect functional weight for type {kind}")

    seen_keys = set()
    actual = {}
    claimed = 0
    for line in key_rows:
        key, offset, size = line.split("\t")
        start, count = int(offset), int(size)
        if key in seen_keys or start != claimed or count < 1 or start + count > len(rows):
            raise ValueError(f"Duplicate key or invalid range: {key!r}")
        seen_keys.add(key)
        claimed += count
        for row in rows[start:claimed]:
            columns = row.split("\t")
            kind = None
            if len(columns) == 2 and columns[0].startswith(">"):
                kind = int(columns[0][1:])
                if kind in FUNCTION_TYPES:
                    identity = key, kind
                    if identity in actual:
                        raise ValueError(f"Duplicate functional group: {identity!r}")
                    actual[identity] = columns[1]
                    continue
            elif len(columns) > 2 and columns[1].isascii() and columns[1].isdigit():
                kind = int(columns[1])
            if key.startswith("_") or kind in FUNCTION_TYPES:
                raise ValueError(f"Unexpected functional representation: {key!r}")
    if claimed != len(rows):
        raise ValueError("TextMap has unindexed rows")
    if actual != expected:
        missing = expected.keys() - actual.keys()
        extra = actual.keys() - expected.keys()
        changed = [key for key in actual.keys() & expected.keys() if actual[key] != expected[key]]
        raise ValueError(f"Functional mismatch: missing={len(missing)}, extra={len(extra)}, "
                         f"candidate content/order changed={len(changed)}")
    return counts


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("textmap", type=Path)
    args = parser.parse_args()
    try:
        result = check(args.textmap)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"Functional TextMap verification failed: {error}\n")
    print(f"Functional TextMap verified: {sum(result.values())} groups "
          f"({', '.join(f'type {kind}: {result[kind]}' for kind in sorted(result))}).")
