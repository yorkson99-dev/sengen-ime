#!/usr/bin/env python3
"""Wrap the existing full-size brand artwork in a native Icon Composer asset.
No new artwork or user files are created; the OS supplies the outer icon mask.
"""
import json
import shutil
import sys
from pathlib import Path
root = Path(sys.argv[1])
icon = root / 'Sources/vChewingIME_macOS/Resources/SengenIcon.icon'
(icon / 'Assets').mkdir(parents=True, exist_ok=True)
shutil.copy2(root / 'Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Resources/SengenBrand.png', icon / 'Assets/Artwork.png')
# Keep the artwork close to native size so the system mask does not crop its edges.
payload = {'fill': {'solid': 'srgb:0.025,0.12,0.23,1'}, 'groups': [{
    'layers': [{'image-name': 'Artwork.png', 'name': '川源品牌',
                'position': {'scale': 1.02, 'translation-in-points': [0, 0]}}],
    'shadow': {'kind': 'neutral', 'opacity': 0},
    'translucency': {'enabled': False, 'value': 0}
}], 'supported-platforms': {'squares': 'shared', 'circles': 'shared'}}
(icon / 'icon.json').write_text(json.dumps(payload, ensure_ascii=False, indent=2) + '\n')
