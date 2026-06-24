# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

OpenCPN (Open Chart Plotter Navigator) is a cross-platform marine chart-plotter / navigation
application written in C++ on top of **wxWidgets 3.0+**. It runs on Linux (GTK3), Windows, macOS,
and Android (wxQt). Build system is **CMake (>= 3.15)**. Current version is in `VERSION.cmake`.

Full developer/build documentation lives at <https://opencpn-manuals.github.io/main/opencpn-dev/>.

## Build & test

```bash
# Linux build deps (Debian/Ubuntu): installs everything in ci/control
sudo apt install devscripts equivs
sudo mk-build-deps -i -r ci/control

# Configure + build
cmake -B build -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build           # or: cd build && make -j$(nproc)

# Run the unit test suite (builds the test exes, then runs them)
cmake --build build --target run-tests     # or, in build/: make run-tests
```

On Linux some IPC/DBus tests need a session bus, so CI runs `dbus-run-session make run-tests`.
Tests are **disabled on sanitizer builds** — `run-tests` becomes a no-op when `ENABLE_SANITIZER` is set.

### Running a single test

The suites use GoogleTest. The main test binary is `build/test/tests`; filter with gtest flags:

```bash
./build/test/tests --gtest_filter='SuiteName.*'
ctest --test-dir build -R <regex>          # alternative, via ctest
```

Other test executables: `buffer_tests`, `ipc-srv-tests`, `dbus_tests`, `test_config`.

### Useful CMake options

- `-DOCPN_USE_GL=OFF` — disable OpenGL chart rendering (CI builds a no-GL variant).
- `-DENABLE_SANITIZER=address` — AddressSanitizer build (CI does this).
- `-DOCPN_USE_BUNDLED_LIBS=ON|OFF|<comma-list>` — use bundled vs. system copies of `libs/` deps.
- `-DOCPN_DISTRO_BUILD=ON -DOCPN_CI_BUILD=ON` — packaging/CI versioning rules (used by distro packages).
- `-DOCPN_TARGET_TUPLE="Android-arm64;16;arm64"` — Android cross build (uses `buildandroid/build_android.cmake`).

Platform build helpers live in `buildlinux/`, `buildwin/`, `buildosx/`, `buildandroid/`, and the
`ci/` scripts (e.g. `ci/generic-build-debian.sh`, `ci/generic-build-macos.sh`) are the canonical
recipes the CI workflows in `.github/workflows/` invoke.

## Code style

- C++ is formatted with **clang-format**, config in `.clang-format` (based on Google style, 2-space indent).
  `libs/`, `data/`, and `*.java/*.json/*.tcd` files are excluded from formatting.
- A **pre-commit** config (`.pre-commit-config.yaml`) runs clang-format + whitespace/EOF fixers;
  `clang-format-check.yml` enforces formatting in CI. Run `pre-commit run --all-files` before pushing.
- `./check-pr <PR-url>` checks a contributor branch for whitespace errors.

## Architecture

The single most important structural fact: the codebase is split into a **GUI-independent core
("model")** and the **GUI layer** on top of it. The model is what lets the headless CLI and the
unit tests run without a display.

### Top-level targets (wired in the root `CMakeLists.txt`)

- **`model/`** → `ocpn::model` (INTERFACE) and `ocpn::model-src` (OBJECT lib). The core: navigation
  objects (routes/tracks/waypoints in `route`, `track`, `routeman`, `nav_object_database`), the
  communication subsystem, plugin loading, config (`config_vars`), platform abstraction
  (`base_platform`), persistence. **No wxWidgets GUI dependencies** — `cli/` and `test/` link against
  `ocpn::model-src`. When adding core logic, prefer putting it here so it stays testable headless.
- **`gui/`** → the main `opencpn` target (an executable on desktop, a shared lib named `gorp` on
  Android). Source list is `GUI_SRC` in the root `CMakeLists.txt` (files under `gui/src/`). This is
  the chart canvas (`chcanv`), OpenGL renderer (`gl_chart_canvas`, `gl_tex_*`), S57/vector + raster
  chart display (`s57chart`, `chartimg`, `cm93`, `quilt`), dialogs, toolbar, and the plugin manager
  GUI. Entry point is `gui/src/ocpn_app.cpp`; the main window is `ocpn_frame.cpp`.
- **`cli/`** → `opencpn-cmd`, a headless command-line tool over `ocpn::model-src`.
- **`libs/`** → bundled third-party + internal libraries, each a CMake subproject exposing an
  `ocpn::<name>` alias. Notable **internal** ones: `observable` (see below), `s52plib` (S52 chart
  symbology engine), `geoprim`, `N2KParser`, `nmea0183`.
- **`plugins/`** → in-tree plugins (`dashboard_pi`, `grib_pi`, `chartdldr_pi`, `wmm_pi`), built as
  separately-loaded shared libraries. Downloadable-plugin catalog is `data/ocpn-plugins.xml`.
- **`test/`** → GoogleTest suites.

### Communication subsystem — a three-tier message model (in `model/`)

This is non-obvious and central to how navigation data flows. The layers, bottom-up:

1. **Drivers** (`comm_drv_*`): transport + protocol endpoints — NMEA0183, NMEA2000/N2K, SignalK over
   serial / TCP-UDP / CAN (socketCAN). Drivers register themselves in `comm_drv_registry`;
   `comm_drv_factory` constructs them from `conn_params`.
2. **Raw message bus** (`comm_navmsg_bus`, the `NavMsgBus` singleton): drivers `Notify()` raw
   `NavMsg` objects here; upper layers subscribe.
3. **Application message bus** (`comm_appmsg_bus`, the `AppMsgBus` singleton): decoded/normalized
   messages. `comm_bridge` consumes raw messages, decodes them (`comm_decoder`), arbitrates between
   multiple sources by priority, and publishes app-level messages + updates own-ship state.

### Observable framework (`libs/observable`)

A notify/listen layer over `wxWidgets` used pervasively across `model/` and `gui/` instead of direct
coupling. Three flavors: **EventVar** (`observable_evtvar.h`), **ConfigVar** (config-change
notifications), **GlobalVar** (global-variable change notifications). Thread-safe to `Notify()` from
worker threads, **but the actual Listen() work must execute on the main thread**. Prefer this over
ad-hoc `wxEvtHandler` wiring when connecting model state to GUI.

### Plugin API

The public plugin interface is `include/ocpn_plugin.h` (API version is `API_VERSION_MAJOR` /
`API_VERSION_MINOR` near the top of that file). Loading/lifecycle is in `model/src/plugin_loader.cpp`
+ `plugin_handler.cpp`; the GUI-side manager is `gui/src/pluginmanager.cpp`. When changing the API,
keep `api_*.cpp` shims (e.g. `gui/src/api_121.cpp`, `api_122.cpp`) consistent.

### Chart formats

BSB/KAP raster (`chartimg`), S57 ENC vector + SENC cache (`s57chart`, `s57obj`, `o_senc`,
`senc_manager`), CM93 (`cm93`), and MBTiles (`gui/src/mbtiles/`). Vector symbology is rendered
through `libs/s52plib`.
