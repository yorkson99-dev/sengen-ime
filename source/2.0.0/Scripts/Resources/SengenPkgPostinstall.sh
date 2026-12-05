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
/usr/bin/pgrep -u "$uid" -x Installer >/dev/null 2>&1 || exit 0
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
major="$(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1)"
if [[ "$major" =~ ^[0-9]+$ && "$major" -ge 13 ]]; then
  url='x-apple.systempreferences:com.apple.Keyboard-Settings.extension'
else
  url='x-apple.systempreferences:com.apple.preference.keyboard'
fi
/bin/launchctl asuser "$uid" /usr/bin/sudo -n -u "#$uid" /usr/bin/open "$url" >/dev/null 2>&1 || :
exit 0
