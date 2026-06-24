#!/usr/bin/env bash
#
# OpenCPN Android arm64 — one-click "Run on device" loop (run from your dev machine).
#
# Syncs the working tree to the Linux build host, builds + packages there, pulls
# the APK back, and installs + launches it on the USB-connected Android device.
# This is what the VS Code task "Android: Run on device" invokes.
#
# Config via env (defaults shown):
#   OCPN_ANDROID_BUILD_HOST   ssh target of the Linux x86_64 build host  [joemc3@2524.info]
#   OCPN_ANDROID_REMOTE_DIR   path on the build host (relative to $HOME)  [OpenCPN]
#   ADB                       path to adb            [~/Library/Android/sdk/platform-tools/adb]
#   OCPN_LOCAL_APK            where to save the APK  [~/Downloads/opencpn-fork-arm64-debug.apk]
#   OCPN_SKIP_INSTALL=1       build+package only, skip device install/launch
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"

VPS="${OCPN_ANDROID_BUILD_HOST:-joemc3@2524.info}"
REMOTE_DIR="${OCPN_ANDROID_REMOTE_DIR:-OpenCPN}"
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
LOCAL_APK="${OCPN_LOCAL_APK:-$HOME/Downloads/opencpn-fork-arm64-debug.apk}"
PKG=org.opencpn.opencpn
REMOTE_APK="$REMOTE_DIR/apk_build/build/outputs/apk/debug/apk_build-debug.apk"

echo "== [1/5] sync source -> $VPS:$REMOTE_DIR (build artifacts + bundle preserved) =="
rsync -az --delete \
  --exclude '.git' \
  --exclude '/build-android-arm64' --exclude '/build' \
  --exclude '/cache' --exclude '/androidpkg' --exclude '/apk_build' \
  "$REPO_ROOT/" "$VPS:$REMOTE_DIR/"

echo "== [2/5] build core lib (incremental) on $VPS =="
ssh "$VPS" "bash '$REMOTE_DIR/buildandroid/arm64-build/02-build-core-lib.sh'"

echo "== [3/5] package APK on $VPS =="
ssh "$VPS" "bash '$REMOTE_DIR/buildandroid/arm64-build/03-package-apk.sh'"

if [ "${OCPN_SKIP_INSTALL:-0}" = "1" ]; then
  echo "OCPN_SKIP_INSTALL=1 set — built only. APK on build host: $REMOTE_APK"
  exit 0
fi

echo "== [4/5] pull APK -> $LOCAL_APK =="
scp "$VPS:$REMOTE_APK" "$LOCAL_APK"

echo "== [5/5] install + launch on device =="
"$ADB" install -r "$LOCAL_APK"
"$ADB" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null
echo "Launched $PKG on device."
