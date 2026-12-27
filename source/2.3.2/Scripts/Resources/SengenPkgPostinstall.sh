#!/bin/bash
# SPDX-License-Identifier: MulanPSL-2.0
# Best-effort UI navigation only. The package is successful independently of it.
# root must never launch a GUI as root or execute anything from the user marker.
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ "${3:-}" == "/" ]] || exit 0
app='/Library/Input Methods/Sengen.app'
plist="$app/Contents/Info.plist"
[[ -d "$app" && ! -L '/Library/Input Methods' && ! -L "$app" && ! -L "$app/Contents" && ! -L "$plist" && ! -L "$app/Contents/MacOS" && ! -L "$app/Contents/MacOS/Sengen" ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null)" == dev.yorkson99.inputmethod.Sengen ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :TISInputSourceID' "$plist" 2>/dev/null)" == dev.yorkson99.inputmethod.Sengen ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null)" == '@VERSION@' ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null)" == '@BUILD@' ]] || exit 0
[[ "$(shasum -a 256 "$app/Contents/MacOS/Sengen" 2>/dev/null | cut -d' ' -f1)" == '@APP_SHA@' ]] || exit 0
/usr/bin/codesign --verify --deep --strict "$app" >/dev/null 2>&1 || exit 0
uid="$(/usr/bin/stat -f %u /dev/console 2>/dev/null)"
[[ "$uid" =~ ^[0-9]+$ && "$uid" -ge 501 ]] || exit 0
# A genuine GUI Installer in the current console session plus a fresh,
# matching one-shot request from the Setup handoff is required.
# Command-line / MDM installs without that request do not launch UI.
installer_pid="$(/usr/bin/pgrep -u "$uid" -x Installer 2>/dev/null)" || exit 0
# Refuse ambiguous concurrent Installer processes rather than open prematurely.
[[ "$installer_pid" =~ ^[1-9][0-9]*$ ]] || exit 0
/bin/launchctl print "gui/$uid" >/dev/null 2>&1 || exit 0
marker="/private/tmp/dev.yorkson99.Sengen.Setup.keyboard.$uid.@VERSION@.@BUILD@"
[[ -f "$marker" && ! -L "$marker" ]] || exit 0
[[ "$(/usr/bin/stat -f '%u:%Lp:%l' "$marker" 2>/dev/null)" == "$uid:600:1" ]] || exit 0
size="$(/usr/bin/stat -f %z "$marker" 2>/dev/null)"
mtime="$(/usr/bin/stat -f %m "$marker" 2>/dev/null)"
now="$(/bin/date +%s)"
[[ "$size" == 0 && "$mtime" =~ ^[0-9]+$ ]] || exit 0
(( now >= mtime && now - mtime <= 1800 )) || exit 0
# Version/build are in the exact fixed filename; never open/read the marker.
# Unlink only under the user's identity, not privileged identity.
/usr/bin/sudo -n -u "#$uid" /bin/rm -f -- "$marker" >/dev/null 2>&1 || exit 0
[[ "$(/usr/bin/stat -f %u /dev/console 2>/dev/null)" == "$uid" ]] || exit 0
# The native success window still owns the user's attention. Never open
# Settings synchronously from postinstall. A bounded, unprivileged, one-shot
# worker waits for Installer to exit; no installed helper or launch agent.
IFS= read -r -d '' worker <<'SENGEN_AFTER_INSTALLER' || :
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=C
uid="$1"
installer_pid="$2"
requested_at="$3"
expected_version="$4"
expected_build="$5"
expected_sha="$6"
[[ "$(/usr/bin/id -u)" == "$uid" && "$uid" =~ ^[0-9]+$ && "$uid" -ge 501 ]] || exit 0
session_valid() {
  local now
  now="$(/bin/date +%s)"
  [[ "$(/usr/bin/stat -f %u /dev/console 2>/dev/null)" == "$uid" &&
     "$now" =~ ^[0-9]+$ && "$requested_at" =~ ^[0-9]+$ ]] &&
    (( now >= requested_at && now - requested_at <= 1800 ))
}
while session_valid; do
  pids="$(/usr/bin/pgrep -u "$uid" -x Installer 2>/dev/null)"
  status=$?
  if [[ "$status" == 1 ]]; then break; fi
  [[ "$status" == 0 && "$pids" == "$installer_pid" ]] || exit 0
  /bin/sleep 1
done
session_valid || exit 0
[[ "${status:-}" == 1 ]] || exit 0
# Require a new matching package receipt, not merely a postinstall invocation.
# This suppresses UI for an incomplete install or an old receipt after failure.
receipt="$(/usr/sbin/pkgutil --pkg-info dev.yorkson99.pkg.Sengen 2>/dev/null)" || exit 0
receipt_version="$(printf '%s\n' "$receipt" | /usr/bin/awk -F ': ' '$1=="version" {print $2}')"
receipt_time="$(printf '%s\n' "$receipt" | /usr/bin/awk -F ': ' '$1=="install-time" {print $2}')"
[[ "$receipt_version" == "$expected_version" && "$receipt_time" =~ ^[0-9]+$ ]] || exit 0
(( receipt_time >= requested_at && receipt_time <= $(/bin/date +%s) )) || exit 0
app='/Library/Input Methods/Sengen.app'
plist="$app/Contents/Info.plist"
[[ -d "$app" && ! -L '/Library/Input Methods' && ! -L "$app" && ! -L "$app/Contents" && ! -L "$plist" && ! -L "$app/Contents/MacOS" && ! -L "$app/Contents/MacOS/Sengen" ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null)" == dev.yorkson99.inputmethod.Sengen ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :TISInputSourceID' "$plist" 2>/dev/null)" == dev.yorkson99.inputmethod.Sengen ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null)" == "$expected_version" ]] || exit 0
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null)" == "$expected_build" ]] || exit 0
[[ "$(shasum -a 256 "$app/Contents/MacOS/Sengen" 2>/dev/null | cut -d' ' -f1)" == "$expected_sha" ]] || exit 0
/usr/bin/codesign --verify --deep --strict "$app" >/dev/null 2>&1 || exit 0
major="$(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1)"
if [[ "$major" =~ ^[0-9]+$ && "$major" -ge 13 ]]; then
  url='x-apple.systempreferences:com.apple.Keyboard-Settings.extension'
else
  url='x-apple.systempreferences:com.apple.preference.keyboard'
fi
# Recheck immediately before navigation; a newly opened Installer or switched
# console session must not receive an unsolicited Settings window.
session_valid || exit 0
/usr/bin/pgrep -u "$uid" -x Installer >/dev/null 2>&1
[[ "$?" == 1 ]] || exit 0
/usr/bin/open "$url" >/dev/null 2>&1 || :
exit 0
SENGEN_AFTER_INSTALLER
# Spawn from the console user's bootstrap and UID. The launcher returns
# immediately; postinstall must never wait for the Installer UI to terminate.
# The worker inherits no package stdin/stdout/stderr and only fixed arguments.
/bin/launchctl asuser "$uid" /usr/bin/sudo -n -u "#$uid" /bin/bash -c '
  /usr/bin/nohup /bin/bash -c "$1" sengen-keyboard-after-installer "${@:2}" </dev/null >/dev/null 2>&1 &
' sengen-navigation "$worker" "$uid" "$installer_pid" "$mtime" '@VERSION@' '@BUILD@' '@APP_SHA@' >/dev/null 2>&1 || :
exit 0
