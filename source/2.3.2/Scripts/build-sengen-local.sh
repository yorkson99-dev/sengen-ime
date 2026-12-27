#!/usr/bin/env bash
# Sengen IME local macOS build / packaging only.
# This script is intentionally NOT attached to GitHub Actions.
set -euo pipefail
if [[ -n "${SENGEN_PUBLIC_23_MINIMAL_ENGINE:-}" ]]; then
  echo "The minimal engine flag is internal to the public 2.3.0 App entry." >&2; exit 2
fi
# Reject the retired flag instead of silently building an unintended lane.
if [[ -n "${SENGEN_S8_TRIAL_BUILD:-}" ]]; then
  echo "Retired S8 trial build flag; use the Yukiba runtime entry." >&2; exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
# Read-only entry points shared by the future formal App and Setup routes.
PUBLIC_23_SETUP=0
case "${1:-}" in
  --public-23-app)
    if [[ $# -ne 1 ]]; then echo "Public 2.3.0 App takes no extra arguments." >&2; exit 2; fi
    exec bash Scripts/build-sengen-s8-trial.sh --public-23-app
    ;;
  --public-23-setup)
    if [[ $# -ne 1 ]]; then echo "Public 2.3.0 Setup takes no extra arguments." >&2; exit 2; fi
    PUBLIC_23_SETUP=1
    public_preflight="$(bash Scripts/build-sengen-local.sh --public-23-setup-preflight)"
    PUBLIC_23_BUILD="$(printf '%s' "$public_preflight" | python3 -c 'import json,sys; print(json.load(sys.stdin)["build"])')"
    PUBLIC_23_SET="$(printf '%s' "$public_preflight" | python3 -c 'import json,sys; print(json.load(sys.stdin)["asset_set"])')"
    [[ "$PUBLIC_23_BUILD" =~ ^[1-9][0-9]{0,11}$ && "$PUBLIC_23_SET" =~ ^t2-split(-[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})?$ ]] || exit 2
    PUBLIC_23_APP_RECEIPT_SHA="${SENGEN_PUBLIC_23_APP_RECEIPT_SHA256:?Provide the verified App receipt SHA-256}"
    [[ "$PUBLIC_23_APP_RECEIPT_SHA" =~ ^[a-f0-9]{64}$ ]] || exit 2
    PUBLIC_23_DIST="$ROOT_DIR/dist/public-23/$PUBLIC_23_BUILD"
    for parent in "$ROOT_DIR/dist" "$ROOT_DIR/dist/public-23" "$PUBLIC_23_DIST"; do
      [[ -d "$parent" && ! -L "$parent" ]] || { echo "Missing or linked public 2.3.0 candidate directory: $parent" >&2; exit 2; }
    done
    PUBLIC_23_VERSION="$(printf '%s' "$public_preflight" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
    [[ "$PUBLIC_23_VERSION" == 2.3.0 || "$PUBLIC_23_VERSION" == 2.3.1 || "$PUBLIC_23_VERSION" == 2.3.2 ]] || exit 2
    PUBLIC_23_SETUP_ZIP="$PUBLIC_23_DIST/SengenSetup-$PUBLIC_23_VERSION.zip"
    [[ ! -e "$PUBLIC_23_SETUP_ZIP" && ! -L "$PUBLIC_23_SETUP_ZIP" ]] || {
      echo "Setup candidate already exists; retain the earlier artifact." >&2; exit 2;
    }
    PUBLIC_23_APP_RECEIPT="$PUBLIC_23_DIST/app-receipt.json"
    [[ -f "$PUBLIC_23_APP_RECEIPT" && ! -L "$PUBLIC_23_APP_RECEIPT" ]] || {
      echo "Missing or linked public 2.3.0 App receipt." >&2; exit 2;
    }
    candidate_receipt="$(python3 -B Scripts/prepare-t2-assets.py record-public-23-app \
      "$SENGEN_PUBLIC_23_INPUT_RECEIPT" "$SENGEN_PUBLIC_23_INPUT_RECEIPT_SHA256" "$PUBLIC_23_DIST/Sengen.app")"
    if [[ "$(printf '%s\n' "$candidate_receipt" | shasum -a 256 | cut -d' ' -f1)" != "$PUBLIC_23_APP_RECEIPT_SHA" ]] ||
       ! printf '%s\n' "$candidate_receipt" | cmp -s - "$PUBLIC_23_APP_RECEIPT"; then
      echo "Public 2.3.0 App receipt or candidate fingerprint mismatch." >&2; exit 2
    fi
    ;;
  --public-23-app-preflight|--public-23-setup-preflight)
    if [[ $# -ne 1 ]]; then echo "Public 2.3.0 preflight takes no extra arguments." >&2; exit 2; fi
    for legacy in SENGEN_PRIVATE_T0 SENGEN_PRIVATE_T0M SENGEN_PRIVATE_T1 SENGEN_PRIVATE_T2 \
      SENGEN_PUBLIC_21 SENGEN_BUILD_CHANNEL SENGEN_SPLIT_ASSETS SENGEN_T1_R6_ASSETS \
      SENGEN_T2_RELAY_SET SENGEN_T2_ASSET_SET SENGEN_STATIC_PREFLIGHT SENGEN_YUKIBA_RUNTIME_BUILD \
      SENGEN_APP_SIGN_ID SENGEN_PKG_SIGN_ID SENGEN_NOTARY_PROFILE; do
      if [[ -n "${!legacy:-}" ]]; then echo "Public 2.3.0 preflight rejects external lane flags: $legacy" >&2; exit 2; fi
    done
    phase="${1#--public-23-}"
    exec python3 -B Scripts/prepare-t2-assets.py verify-public-23-inputs "${phase%-preflight}" \
      "${SENGEN_PUBLIC_23_INPUT_RECEIPT:?Provide the fixed public 2.3.0 input receipt}" \
      "${SENGEN_PUBLIC_23_INPUT_RECEIPT_SHA256:?Provide its verified SHA-256}"
    ;;
esac
# Dedicated static preflight skips product executable startup, not static checks.
case "${SENGEN_STATIC_PREFLIGHT:-0}" in
  0|1) ;;
  *) echo "Invalid SENGEN_STATIC_PREFLIGHT" >&2; exit 2 ;;
esac

if [[ -n "${SENGEN_SPLIT_ASSETS:-}" || -n "${SENGEN_T1_R6_ASSETS:-}" || -n "${SENGEN_T2_RELAY_SET:-}" ]]; then
  echo "External split flag is not allowed; use the T0-M lane." >&2; exit 2
fi
case "${SENGEN_PRIVATE_T2:-0}" in
  0|1) ;;
  *) echo "Invalid SENGEN_PRIVATE_T2" >&2; exit 2 ;;
esac
if [[ "${SENGEN_PRIVATE_T2:-0}" == 1 ]]; then
  [[ "${SENGEN_PRIVATE_T1:-0}" != 1 && "${SENGEN_PRIVATE_T0:-0}" != 1 && "${SENGEN_PRIVATE_T0M:-0}" != 1 && "${SENGEN_PUBLIC_21:-0}" != 1 ]] || exit 2
  [[ "${1:-}" == "--private-final" || "${1:-}" == "--private-final-setup" ]] || exit 2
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
  [[ "${1:-}" == "--private-final" || "${1:-}" == "--private-final-setup" ]] || exit 2
  python3 Scripts/check-sengen-version.py --require-t1 --require-r6-delivery
fi
if [[ "${SENGEN_PUBLIC_21:-0}" == 1 ]]; then
  [[ "${SENGEN_PRIVATE_T0:-0}" != 1 && "${SENGEN_PRIVATE_T0M:-0}" != 1 ]] || exit 2
  [[ "${1:-}" == "--private-final" || "${1:-}" == "--private-final-setup" ]] || exit 2
fi
if [[ "${SENGEN_PRIVATE_T0M:-0}" == 1 ]]; then
  [[ "${1:-}" == "--private-final" || "${1:-}" == "--private-final-setup" ]] || exit 2
  [[ "${SENGEN_PRIVATE_T0:-0}" != 1 ]] || exit 2
fi

if [[ "${1:-}" == "--private-final" ]]; then
  if [[ $# -ne 1 || -n "${SENGEN_YUKIBA_RUNTIME_BUILD:-}" || -n "${SENGEN_BUILD_CHANNEL:-}" ]]; then
    echo "Private final is App-only and requires the local product environment." >&2; exit 2
  fi
  python3 Scripts/import-sengen-brand-assets.py --scope app
  exec bash Scripts/build-sengen-s8-trial.sh --private-final
fi

if [[ "${1:-}" == "--private-rc" ]]; then
  if [[ $# -ne 1 || -n "${SENGEN_YUKIBA_RUNTIME_BUILD:-}" || -n "${SENGEN_BUILD_CHANNEL:-}" ]]; then
    echo "Private RC is App-only and requires the local product environment." >&2
    exit 2
  fi
  python3 Scripts/import-sengen-brand-assets.py --scope app
  exec bash Scripts/build-sengen-s8-trial.sh --private-rc
fi

MODE="${1:---app}"
# Product candidates always use the accepted Yukiba-exclusive lane.
# Keep --exclusive as a compatibility alias for existing local commands.
if [[ $# -gt 2 || ( $# -eq 2 && "$2" != "--exclusive" ) ]]; then
  echo "Usage: $0 [--app|--setup|--private-rc-setup|--private-final-setup] [--exclusive]" >&2
  exit 2
fi
# Historical packaging aliases all converge on one Setup ZIP; no loose PKG.
case "$MODE" in
  --pkg|--both) MODE=--setup ;;
  --private-rc-pkg) MODE=--private-rc-setup ;;
esac
case "$MODE" in
  --app|--setup|--private-rc-setup|--private-final-setup|--public-23-setup) ;;
  --signed)
    echo "Signed packaging is locked pending the approved S9.5 release gate." >&2
    exit 2 ;;
  *)
    echo "Usage: $0 [--app|--setup|--private-rc-setup|--private-final-setup] [--exclusive]" >&2
    exit 2 ;;
esac
LANE="--exclusive"
EXPECTED_CHANNEL="yukiba-s8-exclusive-beta"
if [[ -n "${SENGEN_YUKIBA_RUNTIME_BUILD:-}" || -n "${SENGEN_BUILD_CHANNEL:-}" ]]; then
  echo "Unexpected externally supplied build channel; use the product entry without trial environment." >&2
  exit 2
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Sengen must be built on macOS with Xcode and Swift 6.4+." >&2
  exit 1
fi

for command_name in swift make plutil codesign ditto; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Missing required macOS tool: $command_name" >&2
    exit 1
  fi
done

if [[ "${SENGEN_STATIC_PREFLIGHT:-0}" == 1 && "$MODE" != "--app" ]]; then
  echo "Static preflight supports App only; setup preview uses a separate harness." >&2
  exit 2
fi

if [[ "$MODE" == "--signed" ]]; then
  : "${SENGEN_APP_SIGN_ID:?Set SENGEN_APP_SIGN_ID to your Developer ID Application identity}"
  : "${SENGEN_PKG_SIGN_ID:?Set SENGEN_PKG_SIGN_ID to your Developer ID Installer identity}"
  : "${SENGEN_NOTARY_PROFILE:?Set SENGEN_NOTARY_PROFILE to an existing notarytool keychain profile}"
  [[ "$SENGEN_APP_SIGN_ID" == "Developer ID Application: "* ]]
  [[ "$SENGEN_PKG_SIGN_ID" == "Developer ID Installer: "* ]]
  security find-identity -v | grep -F -- "$SENGEN_APP_SIGN_ID" >/dev/null
  security find-identity -v | grep -F -- "$SENGEN_PKG_SIGN_ID" >/dev/null
  xcrun notarytool history --keychain-profile "$SENGEN_NOTARY_PROFILE" >/dev/null
fi

notarize() {
  local submission="$1" staple_target="$2" response
  response="$(xcrun notarytool submit "$submission" --keychain-profile "$SENGEN_NOTARY_PROFILE" --wait --output-format json)"
  printf '%s\n' "$response"
  [[ "$(printf '%s' "$response" | plutil -extract status raw -)" == Accepted ]]
  xcrun stapler staple "$staple_target"
  xcrun stapler validate "$staple_target"
}

sign_app() {
  local app="$1" entitlements="$2" dylib
  for dylib in "$app"/Contents/Frameworks/*.dylib; do
    [[ -f "$dylib" ]] || continue
    codesign --force --sign "$SENGEN_APP_SIGN_ID" --options runtime --timestamp "$dylib"
  done
  local checker="$app/Contents/XPCServices/SengenUpdateChecker.xpc"
  if [[ -d "$checker" ]]; then
    codesign --force --sign "$SENGEN_APP_SIGN_ID" --options runtime --timestamp \
      --preserve-metadata=entitlements "$checker"
  fi
  if [[ -n "$entitlements" ]]; then
    codesign --force --sign "$SENGEN_APP_SIGN_ID" --options runtime --timestamp --entitlements "$entitlements" "$app"
  else
    codesign --force --sign "$SENGEN_APP_SIGN_ID" --options runtime --timestamp "$app"
  fi
  codesign --verify --deep --strict "$app"
}

DIST_DIR="$ROOT_DIR/dist/s8-exclusive"
PRIVATE_PACKAGING=0
FINAL_VERSION_FLAG=--require-final
[[ "${SENGEN_PUBLIC_21:-0}" != 1 ]] || FINAL_VERSION_FLAG=--require-public-21
if [[ "${SENGEN_PRIVATE_T0M:-0}" == 1 ]]; then
  [[ "$MODE" == "--private-final-setup" ]] || exit 2
  FINAL_VERSION_FLAG=--require-t0m
fi
if [[ "${SENGEN_PRIVATE_T1:-0}" == 1 ]]; then
  [[ "$MODE" == "--private-final-setup" ]] || exit 2
  FINAL_VERSION_FLAG=--require-t1
fi
if [[ "${SENGEN_PRIVATE_T2:-0}" == 1 ]]; then
  [[ "$MODE" == "--private-final-setup" ]] || exit 2
  FINAL_VERSION_FLAG=--require-t2
  python3 Scripts/prepare-t2-assets.py verify-set "${SENGEN_T2_ASSET_SET:-t2-split}"
fi
verify_split_bundle() {
  if [[ "$PUBLIC_23_SETUP" == 1 ]]; then
    python3 Scripts/prepare-t2-assets.py verify-bundle-set "$PUBLIC_23_SET" "$1/Contents/Resources"
  elif [[ "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
    python3 Scripts/prepare-t2-assets.py verify-bundle-set "${SENGEN_T2_ASSET_SET:-t2-split}" "$1/Contents/Resources"
  elif [[ "$FINAL_VERSION_FLAG" == "--require-t1" ]]; then
    python3 Scripts/prepare-t1-r6-assets.py --verify-bundle "$1/Contents/Resources"
  else
    node Scripts/sengen-split-t0-assets.mjs --verify-bundle "$ROOT_DIR/LexiconZone/Build/VanguardFactoryDict4Typing.txtMap" "$1/Contents/Resources"
  fi
}
if [[ "${SENGEN_PRIVATE_T0:-0}" == 1 ]]; then
  [[ "$MODE" == "--private-final-setup" ]] || exit 2
  FINAL_VERSION_FLAG=--require-t0
fi
if [[ "$PUBLIC_23_SETUP" == 1 ]]; then
  # A fixed local artifact, with the same strict archive round trips as private candidates.
  PRIVATE_PACKAGING=1
  FINAL_VERSION_FLAG=--require-public-23
  EXPECTED_CHANNEL=""
  DIST_DIR="$PUBLIC_23_DIST"
  SOURCE_APP="$DIST_DIR/Sengen.app"
  RC_SOURCE_VERSION="$PUBLIC_23_VERSION"
  python3 Scripts/import-sengen-brand-assets.py --scope all
elif [[ "$MODE" == "--private-rc-setup" || "$MODE" == "--private-final-setup" ]]; then
  PRIVATE_PACKAGING=1
  [[ $# -eq 1 ]] || exit 2
  DIST_DIR="$ROOT_DIR/dist/private-rc"
  SOURCE_APP="$DIST_DIR/Sengen.app"
  EXPECTED_CHANNEL=private-rc
  if [[ "$MODE" == "--private-final-setup" ]]; then
    DIST_DIR="$ROOT_DIR/dist/private-final"
    [[ "$FINAL_VERSION_FLAG" != "--require-t0m" ]] || DIST_DIR="$ROOT_DIR/dist/private-t0m"
    [[ "$FINAL_VERSION_FLAG" != "--require-public-21" ]] || DIST_DIR="$ROOT_DIR/dist/public-21"
    [[ "$FINAL_VERSION_FLAG" != "--require-t1" ]] || DIST_DIR="$ROOT_DIR/dist/private-t1"
    if [[ "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
      T2_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ROOT_DIR/Release-Version.plist")"
      DIST_DIR="$ROOT_DIR/dist/private-t2/$T2_BUILD"
    fi
    SOURCE_APP="$DIST_DIR/Sengen.app"
    EXPECTED_CHANNEL=""
    python3 Scripts/check-sengen-version.py "$FINAL_VERSION_FLAG"
  else
    python3 Scripts/check-sengen-version.py --require-rc
  fi
  python3 Scripts/import-sengen-brand-assets.py --scope all
  [[ -d "$SOURCE_APP" && ! -L "$SOURCE_APP" ]]
  RC_SOURCE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Release-Version.plist")"
  case "$RC_SOURCE_VERSION" in
    2.0.0)
      [[ "$MODE" == "--private-final-setup" ]]
      APPROVED_APP_SHA="${SENGEN_FINAL_APP_SHA256:?Provide the verified final local build receipt SHA-256}"
      [[ "$APPROVED_APP_SHA" =~ ^[a-f0-9]{64}$ ]]
      ;;
    2.1.0)
      [[ "$FINAL_VERSION_FLAG" == "--require-t0m" || "$FINAL_VERSION_FLAG" == "--require-public-21" ]]
      APPROVED_APP_SHA="${SENGEN_FINAL_APP_SHA256:?Provide the verified T0-M local build receipt SHA-256}"
      [[ "$APPROVED_APP_SHA" =~ ^[a-f0-9]{64}$ ]]
      ;;
    2.2.0)
      [[ "$FINAL_VERSION_FLAG" == "--require-t1" ]]
      APPROVED_APP_SHA="${SENGEN_FINAL_APP_SHA256:?Provide the verified T1 local build receipt SHA-256}"
      [[ "$APPROVED_APP_SHA" =~ ^[a-f0-9]{64}$ ]]
      ;;
    2.3.0|2.3.1|2.3.2)
      [[ "$FINAL_VERSION_FLAG" == "--require-t2" ]]
      APPROVED_APP_SHA="${SENGEN_FINAL_APP_SHA256:?Provide the verified T2 local build receipt SHA-256}"
      [[ "$APPROVED_APP_SHA" =~ ^[a-f0-9]{64}$ ]]
      ;;
    2.0.0-rc.4) APPROVED_APP_SHA="3897fa2f8d189b663da043d66a507c8964927f4e592ee4958972a96761d6a695" ;;
    2.0.0-rc.5)
      # Must be supplied from the independently checked local RC5 build receipt.
      APPROVED_APP_SHA="${SENGEN_RC5_APP_SHA256:?Provide the verified RC5 local build receipt SHA-256}"
      [[ "$APPROVED_APP_SHA" =~ ^[a-f0-9]{64}$ ]]
      ;;
    *) echo "Unsupported private RC packaging version" >&2; exit 2 ;;
  esac
  [[ "$(shasum -a 256 "$SOURCE_APP/Contents/MacOS/Sengen" | cut -d' ' -f1)" == "$APPROVED_APP_SHA" ]]
  if [[ "$FINAL_VERSION_FLAG" == "--require-t0m" || "$FINAL_VERSION_FLAG" == "--require-public-21" || "$FINAL_VERSION_FLAG" == "--require-t1" || "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
    verify_split_bundle "$SOURCE_APP"
  else
    MAP="$(find "$SOURCE_APP/Contents/Resources" -type f -name VanguardFactoryDict4Typing.txtMap -print)"
    [[ -f "$MAP" && "$(shasum -a 256 "$MAP" | cut -d' ' -f1)" == "6b3fa4e1303464032d370bad021d364e0625766dd89162fcdd776fd814da1ab3" ]]
    python3 Scripts/sengen-check-functional-textmap.py "$MAP"
  fi
else
  python3 Scripts/check-sengen-version.py --require-beta

  # Verify original artwork before starting an expensive build. No extraction on build.
  if [[ "$MODE" == "--app" ]]; then
    python3 Scripts/import-sengen-brand-assets.py --scope app
  else
    python3 Scripts/import-sengen-brand-assets.py --scope all
  fi
  echo "[Sengen] Building locally. No GitHub Actions jobs will be started."
  # The main package has a relay plugin that requires these three prebuilt files.
  # Even a direct script invocation must prepare the host-only lexicon first.
  sh Scripts/ensure-lexicon-assets.sh "$ROOT_DIR"
  bash Scripts/ensure-moe-assets.sh "$ROOT_DIR"
  # Menu icon PNGs are fixed, tracked Sengen artwork; no runtime regeneration.
  # All icon renditions are prepared by the exclusive build entry below.
  bash Scripts/build-sengen-s8-trial.sh --exclusive
  SOURCE_APP="$ROOT_DIR/dist/s8-exclusive/Sengen.app"
fi
if [[ ! -d "$SOURCE_APP/Contents" ]]; then
  echo "Build completed without Sengen.app at $SOURCE_APP" >&2
  exit 1
fi

PLIST="$SOURCE_APP/Contents/Info.plist"
if [[ "$PUBLIC_23_SETUP" == 1 ]]; then
  # The public, stage-free identity and exact source build were checked by record-public-23-app.
  python3 Scripts/check-sengen-version.py --plist "$PLIST" --verify-module-versions
elif [[ "$MODE" == "--private-final-setup" ]]; then
  python3 Scripts/check-sengen-version.py --plist "$PLIST" "$FINAL_VERSION_FLAG" --verify-module-versions
elif [[ "$MODE" == "--private-rc-setup" ]]; then
  python3 Scripts/check-sengen-version.py --plist "$PLIST" --require-rc --channel "$EXPECTED_CHANNEL" --verify-module-versions
else
  python3 Scripts/check-sengen-version.py --plist "$PLIST" --require-beta --channel "$EXPECTED_CHANNEL" --verify-module-versions
fi
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")"
EXPECTED_BUNDLE_ID="dev.yorkson99.inputmethod.Sengen"
if [[ "$BUNDLE_ID" != "$EXPECTED_BUNDLE_ID" ]]; then
  echo "Refusing to package: unexpected bundle ID '$BUNDLE_ID'." >&2
  echo "The original vChewing.app must not be shipped as Sengen." >&2
  exit 1
fi

SOURCE_ID="$(/usr/libexec/PlistBuddy -c 'Print :TISInputSourceID' "$PLIST")"
if [[ "$SOURCE_ID" != "$EXPECTED_BUNDLE_ID" ]]; then
  echo "Refusing to package: wrong root input source ID '$SOURCE_ID'." >&2
  exit 1
fi
MODE_SOURCE_ID="$(/usr/libexec/PlistBuddy -c 'Print :ComponentInputModeDict:tsInputModeListKey:dev.yorkson99.inputmethod.Sengen.IMECHT:TISInputSourceID' "$PLIST")"
if [[ "$MODE_SOURCE_ID" != "$EXPECTED_BUNDLE_ID.IMECHT" ]]; then
  echo "Refusing to package: expected traditional Sengen input mode is missing." >&2
  exit 1
fi
EXECUTABLE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
if [[ "$EXECUTABLE_NAME" != "Sengen" || ! -f "$SOURCE_APP/Contents/MacOS/Sengen" ]]; then
  echo "Refusing to package: executable mismatch." >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
if [[ -z "$VERSION" ]]; then
  echo "Refusing to package: missing version." >&2
  exit 1
fi

if [[ "$PRIVATE_PACKAGING" == 1 ]]; then
  [[ "$VERSION" == "$RC_SOURCE_VERSION" ]]
  APP_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
  if [[ "$FINAL_VERSION_FLAG" == "--require-t1" || "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
    [[ "$APP_BUILD" == "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ROOT_DIR/Release-Version.plist")" ]]
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :SengenStageVersion' "$PLIST")" == "$(/usr/libexec/PlistBuddy -c 'Print :SengenStageVersion' "$ROOT_DIR/Release-Version.plist")" ]]
  fi
  case "$VERSION:$APP_BUILD" in
    2.0.0:15) [[ "$FINAL_VERSION_FLAG" == "--require-final" ]] ;;
    2.0.0:*) [[ "$FINAL_VERSION_FLAG" == "--require-t0" ]] ;;
    2.1.0:*) [[ "$FINAL_VERSION_FLAG" == "--require-t0m" || "$FINAL_VERSION_FLAG" == "--require-public-21" ]] ;;
    2.2.0:*) [[ "$FINAL_VERSION_FLAG" == "--require-t1" ]] ;;
    2.3.0:*|2.3.1:*|2.3.2:*)
      if [[ "$PUBLIC_23_SETUP" == 1 ]]; then
        [[ "$APP_BUILD" == "$PUBLIC_23_BUILD" ]]
      else
        [[ "$FINAL_VERSION_FLAG" == "--require-t2" ]]
      fi
      ;;
    2.0.0-rc.4:13|2.0.0-rc.5:14) [[ "$MODE" == "--private-rc-setup" ]] ;;
    *) echo "Private RC version/build mismatch" >&2; exit 2 ;;
  esac
  ARCHS="$(lipo -archs "$SOURCE_APP/Contents/MacOS/Sengen")"
  [[ "$ARCHS" == "x86_64 arm64" || "$ARCHS" == "arm64 x86_64" ]]
  codesign -dv "$SOURCE_APP" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null
elif [[ "${SENGEN_STATIC_PREFLIGHT:-0}" == 1 ]]; then
  echo "STATIC_PREFLIGHT: product executable checks NOT_RUN"
else
  "$SOURCE_APP/Contents/MacOS/Sengen" --validate-bundled-lexicon
  "$SOURCE_APP/Contents/MacOS/Sengen" --validate-moe-lexicon
fi
# The built resource bundle must actually contain the approved icon.
YUKIBA_ART="$ROOT_DIR/Packages/SengenMacOS/Sources/SengenMacOS/Resources/YukibaBrand.webp"
BUILT_YUKIBA="$(find "$SOURCE_APP/Contents/Resources" -type f -name YukibaBrand.webp -print)"
if [[ -z "$BUILT_YUKIBA" || ! -f "$BUILT_YUKIBA" ]] || ! cmp -s "$YUKIBA_ART" "$BUILT_YUKIBA"; then
  echo "Missing or mismatched Yukiba artwork in built App." >&2
  exit 1
fi
test -s "$SOURCE_APP/Contents/Resources/ThirdPartyNotices/SENGEN-RELEASE-NOTICES.txt"
test -s "$SOURCE_APP/Contents/Resources/LICENSE.txt"
cmp "$ROOT_DIR/LICENSE.txt" "$SOURCE_APP/Contents/Resources/LICENSE.txt"
for notice in AUTHORS COPYING UPSTREAM_SNAPSHOT.md SENGEN-RELEASE-NOTICES.txt; do
  test -s "$SOURCE_APP/Contents/Resources/ThirdPartyNotices/$notice"
done
codesign --verify --deep --strict "$SOURCE_APP"

echo "[Sengen] Ready: $DIST_DIR/Sengen.app"
echo "Manual install: copy Sengen.app to ~/Library/Input Methods/ and log out/in."

if [[ "$MODE" != "--app" ]]; then
  SETUP_ART="$ROOT_DIR/Scripts/Resources/SengenSetupBackground.webp"
  if [[ "$PUBLIC_23_SETUP" == 1 ]]; then
    STAGING="$(mktemp -d "$PUBLIC_23_DIST/.setup.XXXXXXXX")"
  else
    STAGING="$(mktemp -d "${TMPDIR:-/tmp/}sengen-setup.XXXXXX")"
  fi
  trap 'rm -rf "$STAGING"' EXIT
  OUTPUT_DIR="$DIST_DIR"
  # User-approved tutorial is an exact local input; never download or substitute it.
  TUTORIAL_SOURCE="${SENGEN_SETUP_TUTORIAL:-$ROOT_DIR/Scripts/Resources/SengenActivationTutorial.mp4}"
  TUTORIAL_SHA="9571448eee0f8926d9cfe911ac7049f2e86adba5d0388ef0e37d1acb5e447d98"
  if [[ ! -f "$TUTORIAL_SOURCE" || -L "$TUTORIAL_SOURCE" || "$(shasum -a 256 "$TUTORIAL_SOURCE" | cut -d' ' -f1)" != "$TUTORIAL_SHA" ]]; then
    echo "Missing or mismatched approved activation tutorial. Set SENGEN_SETUP_TUTORIAL to the exact reviewed MP4." >&2
    exit 2
  fi
  # Native system PKG is an internal Setup resource, never a loose release artifact.
  command -v pkgbuild >/dev/null 2>&1 || {
    echo "Missing pkgbuild; Xcode Command Line Tools may not be installed." >&2
    exit 1
  }
  PAYLOAD_ROOT="$STAGING/payload"
  mkdir -p "$PAYLOAD_ROOT/Library/Input Methods"
  PAYLOAD_APP="$PAYLOAD_ROOT/Library/Input Methods/Sengen.app"
  ditto "$SOURCE_APP" "$PAYLOAD_APP"
  # The unsigned test PKG must contain the very same candidate, never an
  # independently rebuilt or stale standard-lane executable.
  diff -qr "$SOURCE_APP" "$PAYLOAD_APP"
  codesign --verify --deep --strict "$PAYLOAD_APP"
  OUTPUT_DIR="$DIST_DIR"
  PKG_SIGNING=()
  if [[ "$MODE" == "--signed" ]]; then
    OUTPUT_DIR="$STAGING/verified-release"
    mkdir -p "$OUTPUT_DIR"
    PAYLOAD_APP="$PAYLOAD_ROOT/Library/Input Methods/Sengen.app"
    codesign -d --entitlements - "$PAYLOAD_APP" > "$STAGING/payload-entitlements.plist"
    /usr/libexec/PlistBuddy -c 'Delete :com.apple.security.cs.disable-library-validation' "$STAGING/payload-entitlements.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c 'Delete :com.apple.security.get-task-allow' "$STAGING/payload-entitlements.plist" 2>/dev/null || true
    sign_app "$PAYLOAD_APP" "$STAGING/payload-entitlements.plist"
    ditto -c -k --keepParent "$PAYLOAD_APP" "$STAGING/payload.zip"
    notarize "$STAGING/payload.zip" "$PAYLOAD_APP"
    PKG_SIGNING=(--sign "$SENGEN_PKG_SIGN_ID" --timestamp)
  fi
  # All packaging modes keep PKG in private staging only.
  OUTPUT_PKG="$STAGING/Sengen.pkg"
  for candidate in "$OUTPUT_PKG"; do
    if [[ -e "$candidate" || -L "$candidate" ]]; then
      echo "Exclusive candidate retained; move it outside the output path first: $candidate" >&2
      exit 2
    fi
  done
  # Component scripts are fixed, no user-supplied executable or root GUI.
  mkdir -p "$STAGING/pkg-scripts" "$STAGING/pkg-resources"
  APP_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
  WRAPPED_APP_SHA="$(shasum -a 256 "$SOURCE_APP/Contents/MacOS/Sengen" | cut -d' ' -f1)"
  sed -e "s/@VERSION@/$VERSION/g" -e "s/@BUILD@/$APP_BUILD/g" -e "s/@APP_SHA@/$WRAPPED_APP_SHA/g" \
    "$ROOT_DIR/Scripts/Resources/SengenPkgPostinstall.sh" > "$STAGING/pkg-scripts/postinstall"
  chmod 755 "$STAGING/pkg-scripts/postinstall"
  bash -n "$STAGING/pkg-scripts/postinstall"
  cp "$ROOT_DIR/Scripts/Resources/SengenPkgConclusion.html" "$STAGING/pkg-resources/SengenPkgConclusion.html"
  pkgbuild \
    --root "$PAYLOAD_ROOT" \
    --scripts "$STAGING/pkg-scripts" \
    --install-location "/" \
    --identifier "dev.yorkson99.pkg.Sengen" \
    --version "$VERSION" \
    --ownership recommended \
    "$STAGING/SengenComponent.pkg"
  productbuild --distribution "$ROOT_DIR/Scripts/Resources/SengenPkgDistribution.xml" \
    --package-path "$STAGING" --resources "$STAGING/pkg-resources" "$OUTPUT_PKG"
  if [[ "$PRIVATE_PACKAGING" == 1 ]]; then
    pkgutil --expand-full "$OUTPUT_PKG" "$STAGING/expanded"
    EXPANDED_APP="$STAGING/expanded/SengenComponent.pkg/Payload/Library/Input Methods/Sengen.app"
    diff -qr "$SOURCE_APP" "$EXPANDED_APP"
    codesign --verify --deep --strict "$EXPANDED_APP"
    if [[ "$PUBLIC_23_SETUP" == 1 || "$FINAL_VERSION_FLAG" == "--require-t0m" || "$FINAL_VERSION_FLAG" == "--require-public-21" || "$FINAL_VERSION_FLAG" == "--require-t1" || "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
      verify_split_bundle "$EXPANDED_APP"
    else
      EXPANDED_MAP="$(find "$EXPANDED_APP/Contents/Resources" -type f -name VanguardFactoryDict4Typing.txtMap -print)"
      python3 Scripts/sengen-check-functional-textmap.py "$EXPANDED_MAP"
    fi
    cmp -s "$STAGING/pkg-scripts/postinstall" "$STAGING/expanded/SengenComponent.pkg/Scripts/postinstall"
    cmp -s "$STAGING/pkg-resources/SengenPkgConclusion.html" "$STAGING/expanded/Resources/SengenPkgConclusion.html"
  fi
  if [[ "$MODE" == "--signed" ]]; then
    notarize "$OUTPUT_PKG" "$OUTPUT_PKG"
    pkgutil --check-signature "$OUTPUT_PKG"
  fi
  # Setup contains both the direct personal archive and the native system PKG.
  if [[ "$MODE" == "--setup" || "$PRIVATE_PACKAGING" == 1 ]]; then
    SETUP="$STAGING/SengenSetup.app"
    SETUP_ZIP="$OUTPUT_DIR/SengenSetup-$VERSION-setup.4.zip"
    if [[ "$PUBLIC_23_SETUP" == 1 ]]; then
      SETUP_ZIP="$PUBLIC_23_SETUP_ZIP"
    elif [[ "$MODE" == "--private-final-setup" ]]; then
      stage_suffix=""
      if [[ "$FINAL_VERSION_FLAG" == "--require-t0" || "$FINAL_VERSION_FLAG" == "--require-t0m" || "$FINAL_VERSION_FLAG" == "--require-t1" || "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
        stage_suffix="-$(/usr/libexec/PlistBuddy -c 'Print :SengenStageVersion' "$PLIST")"
      fi
      SETUP_ZIP="$OUTPUT_DIR/SengenSetup-$VERSION$stage_suffix.zip"
    fi
    [[ ! -e "$SETUP_ZIP" && ! -L "$SETUP_ZIP" ]] || { echo "Setup candidate already exists; retain the earlier artifact." >&2; exit 2; }
    mkdir -p "$SETUP/Contents/MacOS" "$SETUP/Contents/Resources" "$STAGING/setup-source"
    cp "$ROOT_DIR/Scripts/SengenInstaller.swift" "$STAGING/setup-source/main.swift"
    for arch in arm64 x86_64; do
      swiftc -target "$arch-apple-macos12.0" "$STAGING/setup-source/main.swift" \
        "$ROOT_DIR/Scripts/SengenSetupPresentation.swift" "$ROOT_DIR/Scripts/SengenUninstaller.swift" \
        "$ROOT_DIR/Scripts/SengenSetupVersion.swift" "$ROOT_DIR/Scripts/SengenSetupDataCleanup.swift" -o "$STAGING/setup-$arch"
    done
    lipo -create "$STAGING/setup-arm64" "$STAGING/setup-x86_64" -output "$SETUP/Contents/MacOS/SengenSetup"
    # Use an archive rather than nesting executable code in Resources. Preserve
    # the candidate's signature and metadata; verify an extracted round trip.
    ditto -c -k --keepParent "$SOURCE_APP" "$SETUP/Contents/Resources/SengenPayload.zip"
    PAYLOAD_SHA="$(shasum -a 256 "$SETUP/Contents/Resources/SengenPayload.zip" | cut -d' ' -f1)"
    cp "$OUTPUT_PKG" "$SETUP/Contents/Resources/Sengen.pkg"
    cmp -s "$OUTPUT_PKG" "$SETUP/Contents/Resources/Sengen.pkg"
    PKG_SHA="$(shasum -a 256 "$SETUP/Contents/Resources/Sengen.pkg" | cut -d' ' -f1)"
    WRAPPED_APP_SHA="$(shasum -a 256 "$SOURCE_APP/Contents/MacOS/Sengen" | cut -d' ' -f1)"
    APP_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
    mkdir "$STAGING/setup-roundtrip"
    ditto -x -k "$SETUP/Contents/Resources/SengenPayload.zip" "$STAGING/setup-roundtrip"
    diff -qr "$SOURCE_APP" "$STAGING/setup-roundtrip/Sengen.app"
    codesign --verify --deep --strict "$STAGING/setup-roundtrip/Sengen.app"
    if [[ "$PRIVATE_PACKAGING" == 1 ]]; then
      if [[ "$PUBLIC_23_SETUP" == 1 || "$FINAL_VERSION_FLAG" == "--require-t0m" || "$FINAL_VERSION_FLAG" == "--require-public-21" || "$FINAL_VERSION_FLAG" == "--require-t1" || "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
        verify_split_bundle "$STAGING/setup-roundtrip/Sengen.app"
      else
        EXTRACTED_MAP="$(find "$STAGING/setup-roundtrip/Sengen.app/Contents/Resources" -type f -name VanguardFactoryDict4Typing.txtMap -print)"
        python3 Scripts/sengen-check-functional-textmap.py "$EXTRACTED_MAP"
      fi
    fi
    cp "$SOURCE_APP/Contents/Resources/SengenIcon.icns" "$SETUP/Contents/Resources/SengenIcon.icns"
    cp "$SETUP_ART" "$SETUP/Contents/Resources/SengenSetupBackground.webp"
    cp "$TUTORIAL_SOURCE" "$SETUP/Contents/Resources/SengenActivationTutorial.mp4"
    [[ "$(shasum -a 256 "$SETUP/Contents/Resources/SengenActivationTutorial.mp4" | cut -d' ' -f1)" == "$TUTORIAL_SHA" ]]
    ditto "$SOURCE_APP/Contents/Resources/ThirdPartyNotices" "$SETUP/Contents/Resources/ThirdPartyNotices"
    cp "$SOURCE_APP/Contents/Resources/LICENSE.txt" "$SETUP/Contents/Resources/ThirdPartyNotices/LICENSE.txt"
    cmp "$SOURCE_APP/Contents/Resources/LICENSE.txt" "$SETUP/Contents/Resources/ThirdPartyNotices/LICENSE.txt"
    SETUP_STAGE_METADATA=""
    if [[ "$FINAL_VERSION_FLAG" == "--require-t1" || "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
      SETUP_STAGE_METADATA="<key>SengenStageVersion</key><string>$(/usr/libexec/PlistBuddy -c 'Print :SengenStageVersion' "$PLIST")</string>"
    fi
    cat > "$SETUP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.yorkson99.Sengen.Setup</string>
  <key>CFBundleExecutable</key><string>SengenSetup</string>
  <key>CFBundleName</key><string>川源輸入法安裝管理程式</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$APP_BUILD</string>
  <key>SengenSetupRevision</key><string>4</string>
  $SETUP_STAGE_METADATA
  <key>SengenTutorialSHA256</key><string>$TUTORIAL_SHA</string>
  <key>SengenPackageSHA256</key><string>$PKG_SHA</string>
  <key>SengenPayloadSHA256</key><string>$PAYLOAD_SHA</string>
  <key>SengenAppSHA256</key><string>$WRAPPED_APP_SHA</string>
  <key>CFBundleIconFile</key><string>SengenIcon.icns</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
</dict></plist>
PLIST
    # The Setup describes the same integrated module set as the verified App.
    # Preserve SengenSetupRevision (the existing installer contract).
    python3 - "$PLIST" "$SETUP/Contents/Info.plist" <<'PY'
import plistlib, sys
from pathlib import Path
app, setup = map(Path, sys.argv[1:])
source = plistlib.loads(app.read_bytes())
target = plistlib.loads(setup.read_bytes())
target["SengenModuleVersions"] = source["SengenModuleVersions"]
setup.write_bytes(plistlib.dumps(target, fmt=plistlib.FMT_XML, sort_keys=False))
PY
    if [[ "$FINAL_VERSION_FLAG" == "--require-t1" || "$FINAL_VERSION_FLAG" == "--require-t2" ]]; then
      python3 Scripts/check-sengen-version.py --plist "$SETUP/Contents/Info.plist" "$FINAL_VERSION_FLAG" --verify-module-versions
    else
      # Historical Setup bundles did not carry the private App stage marker.
      # The source App's full lane check has already succeeded.
      python3 Scripts/check-sengen-version.py --plist "$SETUP/Contents/Info.plist" --verify-module-versions
    fi
    codesign --force --sign - "$SETUP"
    codesign --verify --strict "$SETUP"
    "$SETUP/Contents/MacOS/SengenSetup" --verify-ui-assets
    "$SETUP/Contents/MacOS/SengenSetup" --verify-payload
    "$SETUP/Contents/MacOS/SengenSetup" --self-test
    # ZIP root contains exactly the manager and a directly readable Chinese guide.
    # Keep the PKG inside the sealed APP, not beside it.
    RELEASE_ROOT="$STAGING/release-root"
    GUIDE_NAME="解除安裝指引.txt"
    mkdir "$RELEASE_ROOT"
    ditto "$SETUP" "$RELEASE_ROOT/SengenSetup.app"
    cp "$ROOT_DIR/Scripts/Resources/SengenUninstallGuide-zh-Hant.txt" "$RELEASE_ROOT/$GUIDE_NAME"
    ditto -c -k --sequesterRsrc "$RELEASE_ROOT" "$STAGING/verified-setup.zip"
    mkdir "$STAGING/setup-zip-check"
    ditto -x -k "$STAGING/verified-setup.zip" "$STAGING/setup-zip-check"
    # Fail closed if any extra public payload or missing guide appears at root.
    python3 - "$STAGING/setup-zip-check" "$GUIDE_NAME" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
expected = {"SengenSetup.app", sys.argv[2]}
actual = {p.name for p in root.iterdir()}
if actual != expected:
    raise SystemExit(f"Invalid Setup ZIP root: {sorted(actual)}")
app, guide = root / "SengenSetup.app", root / sys.argv[2]
if app.is_symlink() or not app.is_dir() or guide.is_symlink() or not guide.is_file():
    raise SystemExit("Invalid Setup app or guide")
if not (app / "Contents/Resources/Sengen.pkg").is_file():
    raise SystemExit("Missing embedded system PKG")
PY
    cmp -s "$ROOT_DIR/Scripts/Resources/SengenUninstallGuide-zh-Hant.txt" "$STAGING/setup-zip-check/$GUIDE_NAME"
    codesign --verify --strict "$STAGING/setup-zip-check/SengenSetup.app"
    "$STAGING/setup-zip-check/SengenSetup.app/Contents/MacOS/SengenSetup" --verify-payload
    if [[ "$PUBLIC_23_SETUP" == 1 ]]; then
      # Verify the real inputs embedded in the final ZIP, not earlier staging copies.
      WRAPPED_SETUP="$STAGING/setup-zip-check/SengenSetup.app"
      WRAPPED_RES="$WRAPPED_SETUP/Contents/Resources"
      for archive in "$WRAPPED_RES/SengenPayload.zip" "$WRAPPED_RES/Sengen.pkg"; do
        [[ -f "$archive" && ! -L "$archive" ]]
      done
      cmp -s "$WRAPPED_RES/SengenPayload.zip" "$SETUP/Contents/Resources/SengenPayload.zip"
      cmp -s "$WRAPPED_RES/Sengen.pkg" "$OUTPUT_PKG"
      mkdir "$STAGING/verified-personal"
      ditto -x -k "$WRAPPED_RES/SengenPayload.zip" "$STAGING/verified-personal"
      pkgutil --expand-full "$WRAPPED_RES/Sengen.pkg" "$STAGING/verified-system"
      VERIFIED_PERSONAL_APP="$STAGING/verified-personal/Sengen.app"
      VERIFIED_SYSTEM_APP="$STAGING/verified-system/SengenComponent.pkg/Payload/Library/Input Methods/Sengen.app"
      for app in "$VERIFIED_PERSONAL_APP" "$VERIFIED_SYSTEM_APP"; do
        codesign --verify --deep --strict "$app"
      done
      python3 -B Scripts/prepare-t2-assets.py verify-public-23-payloads \
        "$SENGEN_PUBLIC_23_INPUT_RECEIPT" "$SENGEN_PUBLIC_23_INPUT_RECEIPT_SHA256" \
        "$PUBLIC_23_APP_RECEIPT" "$PUBLIC_23_APP_RECEIPT_SHA" \
        "$WRAPPED_SETUP" "$VERIFIED_PERSONAL_APP" "$VERIFIED_SYSTEM_APP"
      PYTHONPATH="$ROOT_DIR/Scripts" python3 -B -c 'import sys; from sengen_public_transaction import exclusive_rename; exclusive_rename(*sys.argv[1:])' \
        "$STAGING/verified-setup.zip" "$SETUP_ZIP"
    else
      [[ ! -e "$SETUP_ZIP" && ! -L "$SETUP_ZIP" ]]
      mv "$STAGING/verified-setup.zip" "$SETUP_ZIP"
    fi
    echo "[Sengen] Ready: $SETUP_ZIP"
    shasum -a 256 "$SETUP_ZIP"
  fi
  echo "Private/local test artifacts only; public distribution and signing remain HOLD."
fi

echo "[Sengen] GitHub Actions was not invoked."
