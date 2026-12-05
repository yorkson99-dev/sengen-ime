#!/usr/bin/env bash
# Official MOE originals are checksum-pinned; no user dictionaries are read.
set -euo pipefail
ROOT="${1:?project root required}"
CACHE="$ROOT/LexiconZone/Build/MOE"
OUT="$CACHE/generated"
RES="$ROOT/Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Resources"
mkdir -p "$CACHE" "$OUT"
ZIP="$CACHE/dict_concised_2014_20260929.zip"
LICENSE="$CACHE/conciseddict_10312.pdf"
if [[ ! -f "$ZIP" ]]; then
  curl -fL --retry 2 'https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/download/dict_concised_2014_20260929.zip' -o "$ZIP.download"
  mv "$ZIP.download" "$ZIP"
fi
if [[ ! -f "$LICENSE" ]]; then
  curl -fL --retry 2 'https://language.moe.gov.tw/001/Upload/Files/site_content/M0001/respub/conciseddict_10312.pdf' -o "$LICENSE.download"
  mv "$LICENSE.download" "$LICENSE"
fi
python3 "$ROOT/Scripts/build-moe-lexicon.py" --archive "$ZIP" --license "$LICENSE" \
  --factory "$ROOT/LexiconZone/Build/VanguardFactoryDict4Typing.txtMap" --output "$OUT" > "$CACHE/audit-summary.json"
for name in SengenMOEIndex.tsv SengenMOEManifest.json dict_concised_2014_20260929.zip MOE-Use-Statement.pdf; do
  if ! cmp -s "$OUT/$name" "$RES/$name"; then cp "$OUT/$name" "$RES/$name"; fi
done
