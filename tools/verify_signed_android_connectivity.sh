#!/usr/bin/env bash
set -euo pipefail
sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}"
apktool=$(find "$sdk_root/build-tools" -name apksigner -print 2>/dev/null | sort -V | tail -1 || true)
if [ -z "$apktool" ] || [ ! -x "$apktool" ]; then
  echo "apksigner not found under $sdk_root/build-tools"
  find /usr/local/lib/android/sdk /opt/android-sdk "$HOME/Android/Sdk" -name apksigner -print 2>/dev/null || true
  exit 1
fi
expected_cert=c35609515411ed0a828732cf6c623e9dd6b71f429b1df3bda3662c07197ff2c2
"$apktool" verify --verbose --print-certs app-release.apk > candidate-signature.txt
grep -F "certificate SHA-256 digest: $expected_cert" candidate-signature.txt
aapt=$(find "$sdk_root/build-tools" -name aapt -print 2>/dev/null | sort -V | tail -1 || true)
test -n "$aapt" && test -x "$aapt"
candidate_badging=$("$aapt" dump badging app-release.apk)
printf '%s\n' "$candidate_badging" | grep -F "package: name='org.sankofa.sankofa_connect'"
candidate_code=$(printf '%s\n' "$candidate_badging" | sed -n "s/.*versionCode='\\([0-9]*\\)'.*/\\1/p" | head -1)
test -n "$candidate_code"
previous_asset=$(gh api "repos/$GITHUB_REPOSITORY/releases?per_page=30" |
  jq -er --arg digest "sha256:$APK_DIGEST" --argjson candidate_code "$candidate_code" '
    [.[] | select(.assets != null)
     | select((try (.name | capture("Echo Android build (?<code>[0-9]+)").code | tonumber) catch -1) < $candidate_code)
     | .assets[]
     | select(.name == "app-release.apk" and .digest != $digest)][0].id')
gh api -H 'Accept: application/octet-stream' \
  "repos/$GITHUB_REPOSITORY/releases/assets/$previous_asset" > previous-echo.apk
"$apktool" verify --verbose --print-certs previous-echo.apk > previous-signature.txt
grep -F "certificate SHA-256 digest: $expected_cert" previous-signature.txt
previous_badging=$("$aapt" dump badging previous-echo.apk)
printf '%s\n' "$previous_badging" | grep -F "package: name='org.sankofa.sankofa_connect'"
previous_code=$(printf '%s\n' "$previous_badging" | sed -n "s/.*versionCode='\\([0-9]*\\)'.*/\\1/p" | head -1)
test -n "$previous_code" && test "$candidate_code" -gt "$previous_code"
test "$candidate_code" -gt "$previous_code"
adb install previous-echo.apk
# Android 11+ restricts shell access to Android/data. Verify the actual
# package-manager in-place upgrade instead of writing to a forbidden path.
adb install -r app-release.apk
installed_code=$(adb shell dumpsys package org.sankofa.sankofa_connect |
  grep -m1 -oE 'versionCode=[0-9]+' | cut -d= -f2 | tr -d '\r')
if [ "$installed_code" != "$candidate_code" ]; then
  printf 'Installed versionCode mismatch: expected=%s actual=%s\n' "$candidate_code" "${installed_code:-<empty>}" >&2
  exit 1
fi
echo "Signed APK upgraded in place without uninstalling the previous app."
adb shell wm size 720x1280
adb shell wm density 200
python3 tools/android_connection_check.py
