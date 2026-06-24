#!/usr/bin/env bash
#
# OpenCPN Android arm64 build — STEP 1: toolchain setup
#
# Run once on a Debian/Ubuntu **x86_64** build host (24.04 tested). Idempotent.
# Installs cmake/JDK/SDK/NDK and the NDK-r26 <-> Qt-5.12 tool shims that
# androiddeployqt needs, then writes ~/.ocpn_android_env.
#
# Why x86_64 Linux: the OpenCPN Android build-support bundle ships x86_64-Linux
# host tools (qmake/androiddeployqt) and Google's NDK host is x86_64-Linux only.
#
set -euo pipefail

OCPN_ANDROID_API="${OCPN_ANDROID_API:-33}"
NDK_VERSION="${OCPN_ANDROID_NDK_VERSION:-26.1.10909125}"
SDK_ROOT="${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}"
CMDLINE_TOOLS_VER="${OCPN_CMDLINE_TOOLS_VER:-11076708}"
ENV_FILE="$HOME/.ocpn_android_env"

echo "== apt build deps (incl. JDK 21 + JDK 8 for Gradle 4.6) =="
export DEBIAN_FRONTEND=noninteractive
sudo apt-get -qq update
sudo apt-get -qq install -y \
  cmake git gettext unzip wget curl \
  python3-pip python3-venv \
  libxcb-cursor0 libxcb-cursor-dev \
  libarchive-dev libjpeg-dev zlib1g-dev libbz2-dev libsndfile1-dev libssl-dev libgles1 \
  default-jdk openjdk-8-jdk

echo "== Android SDK command-line tools =="
mkdir -p "$SDK_ROOT/cmdline-tools"
if [ ! -x "$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager" ]; then
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/cmdtools.zip" \
    "https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS_VER}_latest.zip"
  unzip -q "$tmp/cmdtools.zip" -d "$tmp"
  rm -rf "$SDK_ROOT/cmdline-tools/latest"
  mv "$tmp/cmdline-tools" "$SDK_ROOT/cmdline-tools/latest"
  rm -rf "$tmp"
fi
SDKM="$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager"

echo "== SDK packages: NDK $NDK_VERSION, build-tools 28.0.3, platform-28 + platform-$OCPN_ANDROID_API =="
# build-tools 28 / platform-28 match AGP 3.2.0 used by the bundle's Gradle templates
yes | "$SDKM" --licenses >/dev/null 2>&1 || true
"$SDKM" "platform-tools" \
        "platforms;android-${OCPN_ANDROID_API}" "platforms;android-28" \
        "build-tools;28.0.3" "ndk;${NDK_VERSION}" >/dev/null

NDK_BIN="$SDK_ROOT/ndk/$NDK_VERSION/toolchains/llvm/prebuilt/linux-x86_64/bin"

echo "== arm64 archiver symlink (buildandroid/build_android.cmake expects aarch64-linux-android-ar) =="
ln -sf "$NDK_BIN/llvm-ar" "$NDK_BIN/aarch64-linux-android-ar"

echo "== NDK r26 tool shims for Qt 5.12 androiddeployqt =="
# Qt 5.12 androiddeployqt invokes single-dash long options (-needed-libs, -strip-all)
# which NDK r26's llvm-readobj/llvm-strip reject; translate to double-dash.
for tool in llvm-readobj llvm-strip; do
  if [ ! -f "$NDK_BIN/$tool.real" ]; then
    cp "$NDK_BIN/$tool" "$NDK_BIN/$tool.real"   # cp resolves the llvm multitool symlink
  fi
  cat > "$NDK_BIN/$tool" <<SH
#!/bin/bash
a=()
for x in "\$@"; do
  case "\$x" in
    -needed-libs|--libs) x="--needed-libs" ;;
    -strip-all)          x="--strip-all" ;;
    -strip-debug)        x="--strip-debug" ;;
    -strip-unneeded)     x="--strip-unneeded" ;;
  esac
  a+=("\$x")
done
exec "\$(dirname "\$0")/$tool.real" "\${a[@]}"
SH
  chmod +x "$NDK_BIN/$tool"
done

echo "== write $ENV_FILE =="
cat > "$ENV_FILE" <<EOF
export ANDROID_SDK_ROOT=$SDK_ROOT
export ANDROID_NDK_VERSION=$NDK_VERSION
export ANDROID_NDK_ROOT=\$ANDROID_SDK_ROOT/ndk/\$ANDROID_NDK_VERSION
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
export OCPN_JDK8=/usr/lib/jvm/java-8-openjdk-amd64
export OCPN_ANDROID_API=$OCPN_ANDROID_API
export PATH=\$ANDROID_SDK_ROOT/cmdline-tools/latest/bin:\$ANDROID_SDK_ROOT/platform-tools:\$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin:\$JAVA_HOME/bin:\$PATH
EOF

echo "Done. Next:  source $ENV_FILE  &&  buildandroid/arm64-build/02-build-core-lib.sh"
