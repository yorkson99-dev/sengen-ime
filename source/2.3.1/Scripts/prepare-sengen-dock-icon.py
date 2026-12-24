#!/usr/bin/env python3
"""Wrap the existing full-size brand artwork in a native Icon Composer asset.
No new artwork or user files are created; the OS supplies the outer icon mask.
"""
import argparse
import json
import shutil
from pathlib import Path
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('root', type=Path)
parser.add_argument('output', type=Path, nargs='?')
args = parser.parse_args()
root = args.root
icon = args.output if args.output is not None else root / 'Sources/SengenIME_macOS/Resources/SengenIcon.icon'
# The explicit destination is owned by the caller's new build scratch.
# Do not overwrite an existing generated input.
(icon / 'Assets').mkdir(parents=True, exist_ok=args.output is None)
shutil.copy2(root / 'Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenBrand.png', icon / 'Assets/Artwork.png')
# Keep the artwork close to native size so the system mask does not crop its edges.
payload = {'fill': {'solid': 'srgb:0.025,0.12,0.23,1'}, 'groups': [{
    'layers': [{'image-name': 'Artwork.png', 'name': '川源品牌',
                'position': {'scale': 1.02, 'translation-in-points': [0, 0]}}],
    'shadow': {'kind': 'neutral', 'opacity': 0},
    'translucency': {'enabled': False, 'value': 0}
}], 'supported-platforms': {'squares': 'shared', 'circles': 'shared'}}
(icon / 'icon.json').write_text(json.dumps(payload, ensure_ascii=False, indent=2) + '\n')
