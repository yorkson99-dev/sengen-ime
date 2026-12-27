#!/usr/bin/env bash
# SPDX-License-Identifier: MulanPSL-2.0
# Local Yukiba-exclusive product candidate; does not install, enable or copy models.
set -euo pipefail
if [[ -n "${SENGEN_PUBLIC_23_MINIMAL_ENGINE:-}" ]]; then
  echo "The minimal engine flag is internal to the public 2.3.0 App entry." >&2; exit 2
fi
# Reject the retired flag instead of silently building an unintended lane.
if [[ -n "${SENGEN_S8_TRIAL_BUILD:-}" ]]; then
  echo "Retired S8 trial build flag; use the Yukiba runtime entry." >&2; exit 2
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
public_23=0
public_set=""
if [[ "${1:-}" == "--public-23-app" ]]; then
  [[ $# -eq 1 ]] || exit 2
  public_23=1
  public_preflight="$(bash Scripts/build-sengen-local.sh --public-23-app-preflight)"
  public_build="$(printf '%s' "$public_preflight" | python3 -c 'import json,sys; print(json.load(sys.stdin)["build"])')"
  public_set="$(printf '%s' "$public_preflight" | python3 -c 'import json,sys; print(json.load(sys.stdin)["asset_set"])')"
  [[ "$public_build" =~ ^[1-9][0-9]{0,11}$ && "$public_set" =~ ^t2-split(-[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})?$ ]] || exit 2
  # The candidate may not redirect any generated files or overwrite prior files.
  for parent in dist dist/public-23 .build .build/public-23 .build/public-23/"$public_build" Build Build/Products Build/Products/Release; do
    [[ ! -L "$parent" && ( ! -e "$parent" || -d "$parent" ) ]] || {
      echo "Invalid public 2.3.0 output parent: $parent" >&2; exit 2;
    }
  done
  for existing in "dist/public-23/$public_build" ".build/public-23/$public_build/$public_set" \
    Build/Products/Release/Sengen.app Sources/SengenIME_macOS/Resources/SengenIcon.icon; do
    [[ ! -e "$existing" && ! -L "$existing" ]] || {
      echo "Existing public 2.3.0 artifact retained: $existing" >&2; exit 2;
    }
  done
fi
# Dedicated static preflight skips product executable startup, not static checks.
case "${SENGEN_STATIC_PREFLIGHT:-0}" in
  0|1) ;;
  *) echo "Invalid SENGEN_STATIC_PREFLIGHT" >&2; exit 2 ;;
esac
# No mixed-lane App is supported. Keep the explicit flag as a compatibility alias.
if [[ $# -gt 1 || ( $# -eq 1 && "${1:-}" != "--exclusive" && "${1:-}" != "--stg" && "${1:-}" != "--stg-runtime" && "${1:-}" != "--private-rc" && "${1:-}" != "--private-final" && "${1:-}" != "--public-23-app" ) ]]; then
  echo "Usage: $0 [--exclusive|--stg|--stg-runtime|--private-rc|--private-final|--public-23-app]; mixed/legacy App build retired." >&2
  exit 2
fi
if [[ "$(uname -s)" != Darwin ]]; then
  echo "The Yukiba-exclusive App build requires macOS." >&2
  exit 2
fi
if [[ -n "${SENGEN_SPLIT_ASSETS:-}" || -n "${SENGEN_T1_R6_ASSETS:-}" || -n "${SENGEN_T2_RELAY_SET:-}" ]]; then
  echo "Use the private T0-M build entry to select split assets." >&2; exit 2
fi
case "${SENGEN_PRIVATE_T2:-0}" in
  0|1) ;;
  *) echo "Invalid SENGEN_PRIVATE_T2" >&2; exit 2 ;;
esac
if [[ "${SENGEN_PRIVATE_T2:-0}" == 1 ]]; then
  [[ "${SENGEN_PRIVATE_T1:-0}" != 1 && "${SENGEN_PRIVATE_T0:-0}" != 1 && "${SENGEN_PRIVATE_T0M:-0}" != 1 && "${SENGEN_PUBLIC_21:-0}" != 1 ]] || exit 2
  [[ "${1:-}" == "--private-final" ]] || exit 2
  [[ "${SENGEN_T2_ASSET_SET:-t2-split}" =~ ^t2-split(-[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})?$ ]] || exit 2
  python3 Scripts/check-sengen-version.py --require-t2
elif [[ -n "${SENGEN_T2_ASSET_SET:-}" ]]; then
  echo "T2 asset selection requires the private T2 lane." >&2; exit 2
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
  elif [[ "${SENGEN_PUBLIC_21:-0}" == 1 ]]; then
    version_flag=--require-public-21
  elif [[ "${SENGEN_PRIVATE_T1:-0}" == 1 ]]; then
    version_flag=--require-t1
  elif [[ "${SENGEN_PRIVATE_T2:-0}" == 1 ]]; then
    version_flag=--require-t2
    if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Release-Version.plist)" =~ ^2\.3\.[12]$ ]]; then
      export SENGEN_PUBLIC_23_MINIMAL_ENGINE=1
    fi
  fi
  lane=private-final
  bundle_args=()
  config=Release
elif [[ "$public_23" == 1 ]]; then
  export SENGEN_PUBLIC_23_MINIMAL_ENGINE=1
  unset SENGEN_BUILD_CHANNEL
  expected_channel=""
  lane=public-23
  version_flag=--require-public-23
  bundle_args=()
  config=Release
  python3 Scripts/import-sengen-brand-assets.py --scope app
elif [[ "$lane" == "s9-stg" ]]; then
  expected_channel="$SENGEN_BUILD_CHANNEL"
fi
split_assets=0
case "$version_flag" in
  --require-t0m|--require-public-21|--require-t1|--require-t2|--require-stg-current|--require-public-23)
    split_assets=1
    export SENGEN_SPLIT_ASSETS=1
    flags+=(-Xswiftc -DSENGEN_SPLIT_ASSETS)
    ;;
esac
if [[ "$public_23" != 1 ]]; then
  python3 Scripts/check-sengen-version.py "$version_flag"
fi
r6_t1_assets=0
if [[ "$version_flag" == "--require-t1" ]] || {
  [[ "$version_flag" == "--require-stg-current" ]] &&
    python3 Scripts/check-sengen-version.py --require-t1 --require-r6-delivery >/dev/null 2>&1
}; then
  r6_t1_assets=1
  python3 Scripts/check-sengen-version.py --require-t1 --require-r6-delivery
  python3 Scripts/prepare-t1-r6-assets.py --verify-stage "$root/LexiconZone/Build/t1-r6-split"
  export SENGEN_T1_R6_ASSETS=1
  flags+=(-Xswiftc -DSENGEN_T1_R6_ASSETS)
elif [[ "$version_flag" == "--require-t2" || "$public_23" == 1 ]]; then
  export SENGEN_T2_RELAY_SET="${public_set:-${SENGEN_T2_ASSET_SET:-t2-split}}"
  python3 Scripts/prepare-t2-assets.py verify-set "$SENGEN_T2_RELAY_SET"
  export SENGEN_T1_R6_ASSETS=1
  flags+=(-Xswiftc -DSENGEN_T1_R6_ASSETS)
fi

artifact_lane="$lane"
[[ "$version_flag" != "--require-public-21" ]] || artifact_lane=public-21
[[ "$version_flag" != "--require-t0m" ]] || artifact_lane=private-t0m
[[ "$version_flag" != "--require-t1" ]] || artifact_lane=private-t1
if [[ "$version_flag" == "--require-t2" ]]; then
  build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Release-Version.plist)"
  artifact_lane="private-t2/$build"
elif [[ "$public_23" == 1 ]]; then
  artifact_lane="public-23/$public_build"
fi
scratch="$root/.build/$artifact_lane"
if [[ "$version_flag" == "--require-t2" || "$public_23" == 1 ]]; then
  scratch="$scratch/$SENGEN_T2_RELAY_SET"
fi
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
if [[ "$r6_t1_assets" == 1 || "$version_flag" == "--require-t2" || "$public_23" == 1 ]]; then
  # R6-compatible staged and pinned above; never regenerate or relay old T0 assets.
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
if [[ "$split_assets" == 1 && "$r6_t1_assets" == 0 && "$version_flag" != "--require-t2" && "$public_23" != 1 ]]; then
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
# The public lane uses the art tracked by the pinned commit; sips would rewrite it.
if [[ "$public_23" != 1 ]]; then
  for icon_size in 16 32 64 128 256 512 1024; do
    /usr/bin/sips -z "$icon_size" "$icon_size" "$BRAND_ART" --out "$ASSET_DIR/AppIcon.appiconset/icon_${icon_size}.png" >/dev/null
  done
  /usr/bin/sips -z 128 128 "$BRAND_ART" --out "$ASSET_DIR/AppIconFallback.imageset/AppIconFallback.png" >/dev/null
fi
# Use the fixed tracked menu icon PNGs; the bundler combines their resolutions.
if [[ "$public_23" == 1 ]]; then
  public_icon="$scratch/SengenIcon.icon"
  python3 Scripts/prepare-sengen-dock-icon.py "$root" "$public_icon"
else
  python3 Scripts/prepare-sengen-dock-icon.py "$root"
fi
swift build --scratch-path "$scratch" -c release "${flags[@]}"
bin="$(swift build --scratch-path "$scratch" -c release "${flags[@]}" --show-bin-path)"
if [[ "$public_23" == 1 ]]; then
  swift package --allow-writing-to-package-directory bundle-apps -- --build-dir "$bin" --dock-icon "$public_icon"
elif [[ "$lane" == "private-rc" || "$lane" == "private-final" ]]; then
  swift package --allow-writing-to-package-directory bundle-apps -- --build-dir "$bin"
else
  swift package --allow-writing-to-package-directory bundle-apps -- "${bundle_args[@]}" --build-dir "$bin"
fi
test -d "$app"
if [[ "$public_23" == 1 ]]; then
  [[ "$(lipo -archs "$app/Contents/MacOS/Sengen")" =~ ^(x86_64\ arm64|arm64\ x86_64)$ ]]
  codesign -dv "$app" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null
  codesign --verify --deep --strict "$app"
  # Fail before invoking the candidate if its identity or pinned resources differ.
  source_receipt="$(python3 -B Scripts/prepare-t2-assets.py record-public-23-app \
    "$SENGEN_PUBLIC_23_INPUT_RECEIPT" "$SENGEN_PUBLIC_23_INPUT_RECEIPT_SHA256" "$app")"
elif [[ "$lane" == "private-final" ]]; then
  python3 Scripts/check-sengen-version.py --plist "$app/Contents/Info.plist" "$version_flag" --verify-module-versions
else
  python3 Scripts/check-sengen-version.py --plist "$app/Contents/Info.plist" "$version_flag" --channel "$expected_channel" --verify-module-versions
fi
if [[ "$public_23" == 1 ]]; then
  "$app/Contents/MacOS/Sengen" --validate-bundled-lexicon
elif [[ "$version_flag" == "--require-t2" ]]; then
  python3 Scripts/prepare-t2-assets.py verify-bundle-set "$SENGEN_T2_RELAY_SET" "$app/Contents/Resources"
  "$app/Contents/MacOS/Sengen" --validate-bundled-lexicon
elif [[ "$r6_t1_assets" == 1 ]]; then
  python3 Scripts/prepare-t1-r6-assets.py --verify-bundle "$app/Contents/Resources"
  if [[ "$lane" != "s9-stg" ]]; then
    "$app/Contents/MacOS/Sengen" --validate-bundled-lexicon
  fi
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
if [[ "$public_23" == 1 ]]; then
  # Publish the locally verified App and receipt together, never replace a prior build.
  mkdir -p "$root/dist/public-23"
  stage="$(mktemp -d "$root/dist/public-23/.candidate.XXXXXXXX")"
  trap 'rm -rf -- "$stage"' EXIT
  ditto "$app" "$stage/Sengen.app"
  codesign --verify --deep --strict "$stage/Sengen.app"
  staged_receipt="$(python3 -B Scripts/prepare-t2-assets.py record-public-23-app \
    "$SENGEN_PUBLIC_23_INPUT_RECEIPT" "$SENGEN_PUBLIC_23_INPUT_RECEIPT_SHA256" "$stage/Sengen.app")"
  [[ "$source_receipt" == "$staged_receipt" ]]
  printf '%s\n' "$staged_receipt" > "$stage/app-receipt.json"
  PYTHONPATH="$root/Scripts" python3 -B -c 'import sys; from sengen_public_transaction import exclusive_rename; exclusive_rename(*sys.argv[1:])' \
    "$stage" "$(dirname "$target")"
  trap - EXIT
  echo "Local public 2.3.0 candidate, NOT released or installed: $target"
  shasum -a 256 "$(dirname "$target")/app-receipt.json"
  exit 0
fi
mkdir -p "$(dirname "$target")"
if [[ -e "$target" || -L "$target" ]]; then
  echo "Target appeared during build; refusing to overwrite" >&2
  exit 2
fi
if [[ "$version_flag" == "--require-stg-current" ]]; then
  # Publish this build in a versioned directory so a subsequent build can
  # use the bundler staging path without displacing a prior candidate.
  PYTHONPATH="$root/Scripts" python3 -c 'import sys; from sengen_public_transaction import exclusive_rename; exclusive_rename(*sys.argv[1:])' "$app" "$target"
else
  ditto "$app" "$target"
fi
codesign --verify --deep --strict "$target"
echo "Yukiba-exclusive App built, NOT installed or enabled: $target"
