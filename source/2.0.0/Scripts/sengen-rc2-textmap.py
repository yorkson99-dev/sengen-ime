#!/usr/bin/env python3
"""Reproduce the RC2 TextMap from the private, pinned RC1 Chinese lexicon."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RC1_SHA = "914b980cbc8c25c248ec4b02e2e3f5c1234ae5bc283dcdeb1ab1486a50df0c93"
HEADER = "#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER\n"
VALUES = "#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES\n"
KEYMAP = "#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP\n"
FUNCTION_TYPES = {">4": (223, 0), ">9": (728, -13), ">10": (8, -1)}


def build(source: bytes) -> str:
    if sha256(source).hexdigest() != RC1_SHA:
        raise ValueError("RC1 Chihane fingerprint mismatch")
    head, remainder = source.decode().removeprefix(HEADER).split(VALUES)
    values, index = remainder.split(KEYMAP)
    rows = values.rstrip("\n").split("\n")
    entries = {}
    for line in index.splitlines():
        key, offset, size = line.split("\t")
        start = int(offset)
        entries[key] = rows[start:start + int(size)]

    asset = ROOT / "data/chihane/functional/vanguard-4.9.2.tsv"
    seen = set()
    counts = Counter()
    for line in asset.read_text().split("\n"):
        if not line:
            continue
        key, kind, candidates = line.split("\t")
        if (key, kind) in seen or kind not in FUNCTION_TYPES or not candidates:
            raise ValueError(f"Unexpected functional entry {key!r} / {kind!r}")
        if (kind == ">4") != key.startswith("_"):
            raise ValueError(f"Invalid functional reading {key!r}")
        seen.add((key, kind))
        counts[kind] += 1
        entries.setdefault(key, []).append(f"{kind}\t{candidates}")
    if counts != {kind: count for kind, (count, _) in FUNCTION_TYPES.items()}:
        raise ValueError("Incomplete functional asset")

    corrections = ROOT / "data/chihane/known-case-adjustments-20261203.json"
    for record in json.loads(corrections.read_text())["rc2_additions"]:
        key, word, score = (record[field] for field in ("reading", "word", "score"))
        existing = entries.setdefault(key, [])
        if any(word in row.split("\t")[-1].split("|") for row in existing):
            raise ValueError(f"Duplicate phrase {word}")
        existing.insert(0, f"@{score}\t\a\t{word}")

    output_rows, output_keys = [], []
    for key, group in sorted(entries.items()):
        output_keys.append(f"{key}\t{len(output_rows)}\t{len(group)}")
        output_rows.extend(group)
    head = "\n".join(
        field for field in head.splitlines()
        if not field.startswith(("ENTRY_COUNT\t", "KEY_COUNT\t"))
    )
    counts_header = f"ENTRY_COUNT\t{len(output_rows)}\nKEY_COUNT\t{len(output_keys)}\n"
    defaults = "".join(f"DEFAULT_PROB_{kind[1:]}\t{score}\n"
                       for kind, (_, score) in FUNCTION_TYPES.items())
    return (f"{HEADER}{head}\n{counts_header}{defaults}{VALUES}"
            + "\n".join(output_rows) + "\n" + KEYMAP + "\n".join(output_keys) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rc1_map", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    result = build(args.rc1_map.read_bytes())
    with args.output.open("x", encoding="utf-8", newline="\n") as output:
        output.write(result)
