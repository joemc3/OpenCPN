#!/usr/bin/env bash
#
# OpenCPN Android arm64 build — STEP 3: package the APK
#
# Patches the downloaded Qt bundle (idempotent), prepares a package-source tree
# from buildandroid/android, then runs androiddeployqt + Gradle (under JDK 8) to
# produce a debug-signed arm64 APK.
#
# Output: apk_build/build/outputs/apk/debug/apk_build-debug.apk
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
# shellcheck disable=SC1090
source "$HOME/.ocpn_android_env"

JDK8="${OCPN_JDK8:-/usr/lib/jvm/java-8-openjdk-amd64}"
QROOT="$REPO_ROOT/cache/OCPNAndroidCoreBuildSupport/qt5"
QBASE="$QROOT/build_arm64_O3/qtbase"
QBASE32="$QROOT/build_arm32_19_O3/qtbase"
DEPLOYQT="$QBASE32/bin/androiddeployqt"          # host tool (arch-neutral)
BUILD="$REPO_ROOT/build-android-arm64"
PKG="$REPO_ROOT/androidpkg"                       # working package-source copy
APKOUT="$REPO_ROOT/apk_build"
STDCPP="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so"
APPPKG=org.opencpn.opencpn

[ -f "$BUILD/libgorp.so" ] || { echo "ERROR: $BUILD/libgorp.so missing — run 02-build-core-lib.sh first"; exit 1; }

echo ">> 0. patch the downloaded Qt bundle (idempotent)"
# 0a. arm64 build lacks the *-android-dependencies.xml that tell androiddeployqt to
#     bundle the platform plugin (libqtforandroid.so). Backfill from the arm32 build.
cp -n "$QBASE32"/lib/*-android-dependencies.xml "$QBASE/lib/" 2>/dev/null || true
# 0b. OpenCPN ships modified QtActivity/QtApplication; drop the bundle's STOCK copies
#     so they don't duplicate-class with ours during the Gradle compile.
rm -f "$QBASE/src/android/java/src/org/qtproject/qt5/android/bindings/QtActivity.java" \
      "$QBASE/src/android/java/src/org/qtproject/qt5/android/bindings/QtApplication.java"

echo ">> 1. clean package source"
rm -rf "$PKG"; cp -r "$REPO_ROOT/buildandroid/android" "$PKG"

echo ">> 2. stub OCPNMapsActivity + strip Google Maps (no GMS dependency)"
cat > "$PKG/src/org/opencpn/OCPNMapsActivity.java" <<'JAVA'
package org.opencpn;
import android.app.Activity;
import android.os.Bundle;
public class OCPNMapsActivity extends Activity {
    @Override protected void onCreate(Bundle b){ super.onCreate(b); finish(); }
}
JAVA
rm -f "$PKG/res/layout/activity_maps.xml"
{ grep -rl -e "com.google.android.gms" -e "uiZoomControls" -e "MapView" "$PKG/res" 2>/dev/null || true; } | xargs -r rm -f

echo ">> 3. neutralize GMS in QtActivity.java"
QA="$PKG/src/org/qtproject/qt5/android/bindings/QtActivity.java"
sed -i \
  -e '/import com.google.android.gms.common.GoogleApiAvailability;/d' \
  -e '/GoogleApiAvailability av = GoogleApiAvailability.getInstance();/d' \
  -e '/if(av != null)/d' \
  -e '/av.getOpenSourceSoftwareLicenseInfo/d' \
  "$QA"

echo ">> 3b. bridge OpenCPN's old QtApplication delegate API to the Qt 5.12 loader"
# Stock 5.12 QtLoader calls QtApplication.setQtContextDelegate(Class,Object);
# OpenCPN's QtApplication only has the older setQtActivityDelegate(Object). Add a bridge.
QAPP="$PKG/src/org/qtproject/qt5/android/bindings/QtApplication.java"
if ! grep -q setQtContextDelegate "$QAPP"; then
  python3 - "$QAPP" <<'PYEOF'
import sys
p=sys.argv[1]; s=open(p).read(); i=s.rfind("}")
bridge='\n    // bridge: Qt 5.12 loaders call setQtContextDelegate(Class,Object)\n    public static void setQtContextDelegate(Class<?> clazz, Object listener) { setQtActivityDelegate(listener); }\n'
open(p,"w").write(s[:i]+bridge+s[i:])
PYEOF
fi

echo ">> 4. flatten afilechooser java + point R import at the app package"
cp -r "$PKG/library/afilechooser/src/main/java/ar" "$PKG/src/"
for f in $(grep -rlE "[^a-zA-Z]R\." "$PKG/src/ar" 2>/dev/null); do
  sed -i "/import ar.com.daidalos.afiledialog.R;/d" "$f"
  grep -q "import $APPPKG.R;" "$f" || sed -i "/^package /a import $APPPKG.R;" "$f"
done

echo ">> 5. merge afilechooser resources into app res (value files renamed to avoid clobber)"
for d in "$PKG/library/afilechooser/res"/*; do
  base="$(basename "$d")"; mkdir -p "$PKG/res/$base"
  for f in "$d"/*; do
    fn="$(basename "$f")"
    case "$base" in
      values*) cp "$f" "$PKG/res/$base/daidalos_$fn" ;;
      *)       cp "$f" "$PKG/res/$base/$fn" ;;
    esac
  done
done

echo ">> 6. drop the Ant-style library refs"
rm -rf "$PKG/library" "$PKG/project.properties"

echo ">> 7. patch manifest (lib_name->gorp; drop google/splash meta-data; minSdk21/targetSdk28)"
sed -i \
  -e 's/android:value="opencpn"/android:value="gorp"/g' \
  -e '/com.google.android.geo.API_KEY/d' \
  -e '/com.google.android.gms.version/d' \
  -e '/android.app.splash_screen/d' \
  -e 's/android:minSdkVersion="[0-9]*"/android:minSdkVersion="21"/' \
  -e 's/android:targetSdkVersion="[0-9]*"/android:targetSdkVersion="28"/' \
  "$PKG/AndroidManifest.xml"

echo ">> 8. write deployment-settings.json (arm64)"
cat > "$BUILD/deployment-settings.json" <<JSON
{
  "qt": "$QBASE",
  "sdk": "$ANDROID_SDK_ROOT",
  "sdkBuildToolsRevision": "28.0.3",
  "ndk": "$ANDROID_NDK_ROOT",
  "toolchain-prefix": "llvm",
  "tool-prefix": "llvm",
  "toolchain-version": "4.9",
  "ndk-host": "linux-x86_64",
  "target-architecture": "arm64-v8a",
  "qml-root-path": "$PKG",
  "stdcpp-path": "$STDCPP",
  "useLLVM": true,
  "application-binary": "$BUILD/libgorp.so",
  "android-package-source-directory": "$PKG"
}
JSON

echo ">> 9. androiddeployqt + Gradle (JDK 8)"
rm -rf "$APKOUT"; mkdir -p "$APKOUT/libs/arm64-v8a"
cp "$BUILD/libgorp.so" "$APKOUT/libs/arm64-v8a/"   # stage app binary (replaces 'make install')
JAVA_HOME="$JDK8" PATH="$JDK8/bin:$PATH" \
  "$DEPLOYQT" --input "$BUILD/deployment-settings.json" --output "$APKOUT" \
     --android-platform android-28 --gradle --deployment bundled --no-gdbserver

echo "APK: $(find "$APKOUT" -name '*.apk')"
