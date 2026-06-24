# Building OpenCPN for Android arm64 (from source)

Scripts to build an **arm64-v8a** OpenCPN APK from this source tree and deploy it to a
USB-connected device — the path needed for modern 64-bit-only phones (e.g. Galaxy S25).

> Status: produces an **installable, launchable** APK; the native code (libgorp + Qt)
> loads and runs on-device. The chart **UI does not yet display** — OpenCPN's Android
> Java bindings (`QtActivity`/`QtApplication`) use an older Qt API than the 5.12.2
> build-support bundle's loader/delegate, so the Activity opens then self-closes.
> Reconciling those bindings is the open work (see "Known wall" below).

## Layout

| File | Role |
|------|------|
| `01-setup-toolchain.sh` | One-time: install cmake/JDK21+JDK8/SDK/NDK on the build host + NDK tool shims |
| `02-build-core-lib.sh`  | Configure + build `libgorp.so` (arm64). First run downloads the ~1.3GB Qt/wx bundle |
| `03-package-apk.sh`     | Patch the bundle, prep package source, run androiddeployqt + Gradle → debug APK |
| `run-on-device.sh`      | From your dev machine: sync → build+package on host → pull APK → `adb install` + launch |

## Build host

The Qt/wx support bundle (auto-downloaded by `libs/AndroidLibs.cmake` from
`github.com/bdbcat/OCPNAndroidCoreBuildSupport`) ships **x86_64-Linux** host tools, and
Google's NDK host is x86_64-Linux only. So the build **must run on an x86_64 Linux host**
(bare metal, VM, or cloud). Apple-Silicon Macs can't build it locally; drive a remote
Linux host with `run-on-device.sh` instead (the phone stays on the Mac via `adb`).

Tested on Ubuntu 24.04 x86_64.

## Quick start

On the **build host** (once):
```bash
buildandroid/arm64-build/01-setup-toolchain.sh
source ~/.ocpn_android_env
buildandroid/arm64-build/02-build-core-lib.sh     # ~15-20 min first time
buildandroid/arm64-build/03-package-apk.sh
```

From your **dev machine** (repeatable loop), with the device plugged in:
```bash
OCPN_ANDROID_BUILD_HOST=user@host buildandroid/arm64-build/run-on-device.sh
```
or just use the VS Code task **"Android: Run on device"** (default build task — `Cmd/Ctrl+Shift+B`).
Config via env: `OCPN_ANDROID_BUILD_HOST`, `OCPN_ANDROID_REMOTE_DIR`, `ADB`, `OCPN_SKIP_INSTALL=1`.

## What these scripts work around (NDK r26 vs Qt 5.12)

The build-support bundle is Qt **5.12.2** + wxQt 3.1; we build against **NDK r26b**. Bridging them:
- **`llvm-readobj` / `llvm-strip` shims** — Qt 5.12 androiddeployqt passes single-dash long
  options (`-needed-libs`, `-strip-all`); r26 needs double-dash. (`01-setup`)
- **`--no-gdbserver`** — r26 removed gdbserver. (`03-package`)
- **Backfill `*-android-dependencies.xml`** into the arm64 bundle from the arm32 build, or
  androiddeployqt won't bundle the platform plugin. (`03-package`)
- **Drop the bundle's stock `QtActivity`/`QtApplication`** (OpenCPN ships modified copies). (`03-package`)
- **`QtApplication` delegate bridge** + strip GMS/Maps + flatten the afilechooser library +
  `useLibrary 'org.apache.http.legacy'` + minSdk 21 / build-tools 28 / platform-28 to satisfy
  the bundle's AGP 3.2.0 / Gradle 4.6 (which needs **JDK 8**). (`03-package`)

## Known wall (next work)

OpenCPN's `QtActivity` calls `QtApplication.setQtActivityDelegate(Object)` (old API); the
bundle's 5.12.2 `QtLoader`/`QtActivityLoader`/`QtActivityDelegate` use
`setQtContextDelegate(Class,Object)`. The compile-time bridge gets it to build and load, but
the Activity↔delegate handshake doesn't complete, so the GL surface never attaches and the
Activity finishes (~0.7s). Fixing this means porting OpenCPN's Android Java bindings to match
Qt 5.12.2 (or moving the bundle to a newer Qt/wxQt). That's the goal of the next session.

The Samsung "Android App Compatibility" 16 KB-page warning is **debug-build-only** and harmless
on 4 KB-page devices; a release (non-debuggable) build suppresses it.
