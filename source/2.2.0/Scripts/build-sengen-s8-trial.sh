#!/usr/bin/env bash
# SPDX-License-Identifier: MulanPSL-2.0
# Local Yukiba-exclusive product candidate; does not install, enable or copy models.
set -euo pipefail
# Reject the retired flag instead of silently building an unintended lane.
if [[ -n "${SENGEN_S8_TRIAL_BUILD:-}" ]]; then
  echo "Retired S8 trial build flag; use the Yukiba runtime entry." >&2; exit 2
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
# Dedicated static preflight skips product executable startup, not static checks.
case "${SENGEN_STATIC_PREFLIGHT:-0}" in
  0|1) ;;
  *) echo "Invalid SENGEN_STATIC_PREFLIGHT" >&2; exit 2 ;;
esac
# No mixed-lane App is supported. Keep the explicit flag as a compatibility alias.
if [[ $# -gt 1 || ( $# -eq 1 && "${1:-}" != "--exclusive" && "${1:-}" != "--stg" && "${1:-}" != "--stg-runtime" && "${1:-}" != "--private-rc" && "${1:-}" != "--private-final" ) ]]; then
  echo "Usage: $0 [--exclusive|--stg|--stg-runtime|--private-rc|--private-final]; mixed/legacy App build retired." >&2
  exit 2
fi
if [[ "$(uname -s)" != Darwin ]]; then
  echo "The Yukiba-exclusive App build requires macOS." >&2
  exit 2
fi
if [[ -n "${SENGEN_SPLIT_ASSETS:-}" || -n "${SENGEN_T1_R6_ASSETS:-}" ]]; then
  echo "Use the private T0-M build entry to select split assets." >&2; exit 2
fi
case "${SENGEN_PUBLIC_22:-0}" in
  0|1) ;;
  *) echo "Invalid SENGEN_PUBLIC_22" >&2; exit 2 ;;
esac
if [[ "${SENGEN_PUBLIC_22:-0}" == 1 ]]; then
  [[ "${SENGEN_PRIVATE_T0:-0}" != 1 && "${SENGEN_PRIVATE_T0M:-0}" != 1 && "${SENGEN_PRIVATE_T1:-0}" != 1 && "${SENGEN_PUBLIC_21:-0}" != 1 ]] || exit 2
  [[ "${1:-}" == "--private-final" ]] || exit 2
fi
case "${SENGEN_PRIVATE_T1:-0}" in
  0|1) ;;
  *) echo "Invalid SENGEN_PRIVATE_T1" >&2; exit 2 ;;
esac
if [[ "${SENGEN_PRIVATE_T1:-0}" == 1 ]]; then
  [[ "${SENGEN_PRIVATE_T0:-0}" != 1 && "${SENGEN_PRIVATE_T0M:-0}" != 1 && "${SENGEN_PUBLIC_21:-0}" != 1 ]] || exit 2
  [[ "${1:-}" == "--private-final" ]] || exit 2
fi
if [[ "${SENGEN_PUBLIC_21:-0}" == 1 ]]; then
  [[ "${SENGEN_PRIVATE_T0:-0}" != 1 && "${SENGEN_PRIVATE_T0M:-0}" != 1 ]] || exit 2
  [[ "${1:-}" == "--private-final" ]] || exit 2
fi
if [[ "${SENGEN_PRIVATE_T0M:-0}" == 1 ]]; then
  [[ "${1:-}" == "--private-final" && "${SENGEN_PRIVATE_T0:-0}" != 1 ]] || exit 2
fi
export SENGEN_YUKIBA_RUNTIME_BUILD=1
export SENGEN_BUILD_CHANNEL=yukiba-s8-exclusive-beta
lane="s8-exclusive"
# Local acceptance packages must include both supported Mac architectures.
flags=(-Xswiftc -DSENGEN_YUKIBA_RUNTIME -Xswiftc -DSENGEN_YUKIBA_EXCLUSIVE_BUILD --arch arm64 --arch x86_64)
version_flag=--require-beta
expected_channel="$SENGEN_BUILD_CHANNEL"
bundle_args=(--diagnostic)
app_name="Sengen.app"
config="Diagnostics"
if [[ "${1:-}" == "--stg" || "${1:-}" == "--stg-runtime" ]]; then
  export SENGEN_BUILD_CHANNEL=yukiba-s9-stg
  lane="s9-stg"
  flags+=(-Xswiftc -DSENGEN_STG_BUILD)
  if [[ "${1:-}" == "--stg-runtime" ]]; then
    flags+=(-Xswiftc -DSENGEN_STG_RUNTIME_TRIAL)
    version_flag=--require-stg-current
    bundle_args+=(--stg-current)
  fi
  bundle_args+=(--stg)
  app_name="Sengen STG.app"
  config="Staging"
fi
if [[ "${1:-}" == "--private-rc" ]]; then
  unset SENGEN_BUILD_CHANNEL
  expected_channel=private-rc
  version_flag=--require-rc
  lane=private-rc
  bundle_args=()
  config=Release
elif [[ "${1:-}" == "--private-final" ]]; then
  unset SENGEN_BUILD_CHANNEL
  expected_channel=""
  version_flag=--require-final
  [[ "${SENGEN_PRIVATE_T0:-0}" != 1 ]] || version_flag=--require-t0
  if [[ "${SENGEN_PRIVATE_T0M:-0}" == 1 ]]; then
    version_flag=--require-t0m
  elif [[ "${SENGEN_PUBLIC_22:-0}" == 1 ]]; then
    version_flag=--require-public-22
  elif [[ "${SENGEN_PUBLIC_21:-0}" == 1 ]]; then
    version_flag=--require-public-21
  elif [[ "${SENGEN_PRIVATE_T1:-0}" == 1 ]]; then
    version_flag=--require-t1
  fi
  lane=private-final
  bundle_args=()
  config=Release
elif [[ "$lane" == "s9-stg" ]]; then
  expected_channel="$SENGEN_BUILD_CHANNEL"
fi
split_assets=0
case "$version_flag" in
  --require-t0m|--require-public-21|--require-public-22|--require-t1|--require-stg-current)
    split_assets=1
    export SENGEN_SPLIT_ASSETS=1
    flags+=(-Xswiftc -DSENGEN_SPLIT_ASSETS)
    ;;
esac
python3 Scripts/check-sengen-version.py "$version_flag"
if [[ "$version_flag" == "--require-t1" || "$version_flag" == "--require-public-22" ]]; then
  if [[ "$version_flag" == "--require-t1" ]]; then
    python3 Scripts/check-sengen-version.py --require-t1 --require-r6-delivery
  fi
  python3 Scripts/prepare-t1-r6-assets.py --verify-stage "$root/LexiconZone/Build/t1-r6-split"
  export SENGEN_T1_R6_ASSETS=1
  flags+=(-Xswiftc -DSENGEN_T1_R6_ASSETS)
fi

artifact_lane="$lane"
[[ "$version_flag" != "--require-public-22" ]] || artifact_lane=public-22
[[ "$version_flag" != "--require-public-21" ]] || artifact_lane=public-21
[[ "$version_flag" != "--require-t0m" ]] || artifact_lane=private-t0m
[[ "$version_flag" != "--require-t1" ]] || artifact_lane=private-t1
scratch="$root/.build/$artifact_lane"
app="$root/Build/Products/$config/$app_name"
target="$root/dist/$artifact_lane/$app_name"
if [[ "$version_flag" == "--require-stg-current" ]]; then
  build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Release-Version.plist)"
  target="$root/dist/stg-current/$build/$app_name"
fi
# The upstream bundler replaces Diagnostics/Sengen.app. Never overwrite a
# previously built trial or another diagnostics artifact.
for existing in "$app" "$target"; do
  if [[ -e "$existing" || -L "$existing" ]]; then
    echo "Existing App retained; move it outside the build paths first: $existing" >&2
    exit 2
  fi
done
verify_private_rc_map() {
  local path="$1"
  [[ -f "$path" && ! -L "$path" ]] &&
    [[ "$(shasum -a 256 "$path" | cut -d' ' -f1)" == "6b3fa4e1303464032d370bad021d364e0625766dd89162fcdd776fd814da1ab3" ]] &&
    python3 "$root/Scripts/sengen-check-functional-textmap.py" "$path"
}
if [[ "$version_flag" == "--require-t1" || "$version_flag" == "--require-public-22" ]]; then
  # R6 staged and pinned above; never regenerate or relay old T0 assets.
  :
elif [[ "$lane" == "private-rc" || "$lane" == "private-final" || "$split_assets" == 1 ]]; then
  # Use the audited local TextMap and historical MOE supplement without regenerating either.
  verify_private_rc_map "$root/LexiconZone/Build/VanguardFactoryDict4Typing.txtMap" ||
    { echo "Private RC requires the fixed calibrated TextMap." >&2; exit 2; }
  moe="$root/Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenMOEIndex.tsv"
  [[ -f "$moe" && "$(shasum -a 256 "$moe" | cut -d' ' -f1)" == "2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910" ]]
else
  make assets
fi
if [[ "$split_assets" == 1 && "$version_flag" != "--require-t1" && "$version_flag" != "--require-public-22" ]]; then
  source_map="$root/LexiconZone/Build/VanguardFactoryDict4Typing.txtMap"
  split_dir="$root/LexiconZone/Build/t0m-split"
  if [[ ! -e "$split_dir" && ! -L "$split_dir" ]]; then
    node Scripts/sengen-split-t0-assets.mjs --split-frozen-t0 "$source_map" "$split_dir"
  fi
  node Scripts/sengen-split-t0-assets.mjs --verify-split-directory "$source_map" "$split_dir"
fi
# One source for all AppIcon renditions, the fallback, and the native Dock icon.
# The tracked fallback is already the approved Sengen artwork; resize on Mac
# to avoid adding a second full-size image to the compiled asset catalog.
BRAND_ART="$root/Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenBrand.png"
ASSET_DIR="$root/Sources/SengenIME_macOS/Resources/Images.xcassets"
for icon_size in 16 32 64 128 256 512 1024; do
  /usr/bin/sips -z "$icon_size" "$icon_size" "$BRAND_ART" --out "$ASSET_DIR/AppIcon.appiconset/icon_${icon_size}.png" >/dev/null
done
/usr/bin/sips -z 128 128 "$BRAND_ART" --out "$ASSET_DIR/AppIconFallback.imageset/AppIconFallback.png" >/dev/null
# Use the fixed tracked menu icon PNGs; the bundler combines their resolutions.
python3 Scripts/prepare-sengen-dock-icon.py "$root"
swift build --scratch-path "$scratch" -c release "${flags[@]}"
bin="$(swift build --scratch-path "$scratch" -c release "${flags[@]}" --show-bin-path)"
if [[ "$lane" == "private-rc" || "$lane" == "private-final" ]]; then
  swift package --allow-writing-to-package-directory bundle-apps -- --build-dir "$bin"
else
  swift package --allow-writing-to-package-directory bundle-apps -- "${bundle_args[@]}" --build-dir "$bin"
fi
test -d "$app"
if [[ "$lane" == "private-final" ]]; then
  python3 Scripts/check-sengen-version.py --plist "$app/Contents/Info.plist" "$version_flag" --verify-module-versions
else
  python3 Scripts/check-sengen-version.py --plist "$app/Contents/Info.plist" "$version_flag" --channel "$expected_channel" --verify-module-versions
fi
if [[ "$version_flag" == "--require-t1" || "$version_flag" == "--require-public-22" ]]; then
  python3 Scripts/prepare-t1-r6-assets.py --verify-bundle "$app/Contents/Resources"
  "$app/Contents/MacOS/Sengen" --validate-bundled-lexicon
elif [[ "$split_assets" == 1 ]]; then
  node Scripts/sengen-split-t0-assets.mjs --verify-bundle "$source_map" "$app/Contents/Resources"
  if [[ "$lane" != "s9-stg" ]]; then
    "$app/Contents/MacOS/Sengen" --validate-bundled-lexicon
  fi
elif [[ "$lane" == "private-rc" || "$lane" == "private-final" ]]; then
  map="$(find "$app/Contents/Resources" -type f -name VanguardFactoryDict4Typing.txtMap -print)"
  verify_private_rc_map "$map" ||
    { echo "Private RC packaged TextMap mismatch." >&2; exit 2; }
fi
# The private models must not be bundled or copied from the user's data.
if [[ -n "$(find "$app" -type f \( -name local.json -o -name fiction.json -o -name '*compact-fiction*' \) -print -quit)" ]]; then
  echo "Unexpected research model in trial App" >&2
  exit 2
fi
# Retired Core ML model assets must never leak into a new product candidate.
if [[ -n "$(find "$app" \( -name 'SengenMacBERT*' -o -name 'SengenTinyResearch*' -o -name 'SengenTinyVocabulary.json' -o -name 'SengenP4Model.json' -o -name 'SengenP4HomaContext.json' -o -name 'SengenCollocationWeights.json' \) -print -quit)" ]]; then
  echo "Unexpected retired model asset in S8 App" >&2
  exit 2
fi
codesign --verify --deep --strict "$app"
if [[ "$lane" == "s9-stg" ]]; then
  python3 Scripts/check-sengen-stg.py "$app"
elif [[ "$split_assets" == 1 ]]; then
  "$app/Contents/MacOS/Sengen" --validate-moe-lexicon
elif [[ "$lane" == "private-rc" || "$lane" == "private-final" || "${SENGEN_STATIC_PREFLIGHT:-0}" == 1 ]]; then
  echo "STATIC_PREFLIGHT: product executable checks NOT_RUN"
else
  "$app/Contents/MacOS/Sengen" --validate-bundled-lexicon
  "$app/Contents/MacOS/Sengen" --validate-moe-lexicon
fi
mkdir -p "$(dirname "$target")"
if [[ -e "$target" || -L "$target" ]]; then
  echo "Target appeared during build; refusing to overwrite" >&2
  exit 2
fi
if [[ "$version_flag" == "--require-stg-current" ]]; then
  # Publish this build in a versioned directory so a subsequent build can
  # use the bundler staging path without displacing a prior candidate.
  PYTHONPATH="$root/Scripts" python3 -c 'import sys; from sengen_stg_transaction import exclusive_rename; exclusive_rename(*sys.argv[1:])' "$app" "$target"
else
  ditto "$app" "$target"
fi
codesign --verify --deep --strict "$target"
echo "Yukiba-exclusive App built, NOT installed or enabled: $target"
