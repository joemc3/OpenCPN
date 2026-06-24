#!/usr/bin/env bash
#
# OpenCPN Android arm64 build — STEP 2: build the core library (libgorp.so)
#
# Configures (first run downloads the ~1.3GB Qt/wx support bundle via
# libs/AndroidLibs.cmake) and builds the gorp target. Incremental on re-runs.
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
# shellcheck disable=SC1090
source "$HOME/.ocpn_android_env"

BUILD="$REPO_ROOT/build-android-arm64"
JOBS="${OCPN_BUILD_JOBS:-2}"   # 2 keeps peak RAM modest; raise on a bigger host

mkdir -p "$BUILD"
cd "$BUILD"
if [ ! -f CMakeCache.txt ]; then
  cmake -DCMAKE_BUILD_TYPE=Release \
    -DOCPN_TARGET_TUPLE="Android-arm64;${OCPN_ANDROID_API};arm64" \
    -Dtool_base="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64" \
    "$REPO_ROOT"
fi
make lunasvg                 # build this dep first (avoids a parallel-build race)
make -j"$JOBS" gorp
echo "Built: $BUILD/libgorp.so"
