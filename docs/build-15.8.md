# macOS 15.8 build record (P1-BUILD)

Result: green. `runtime/scripts/build.sh` and `scripts/build_launcher.sh` both exit 0 on macOS 15.8 with the 15.0 deployment floor, and the availability scan finds 0 diagnostics. This replaces an earlier record of a failed build (see "Build fixes required on Xcode 26").

## 1. Host and toolchain

| Item | Value (re-checked) |
|---|---|
| macOS | 15.8 (build 24H23), arm64 |
| Xcode | 26.1 (build 17B55) |
| macOS SDK | 26.1 (`xcrun --show-sdk-version`) |
| clang | Apple clang version 17.0.0 (clang-1700.4.4.1) |
| CMake | 4.5.2 |
| Homebrew / JDK | 7.0.22 / openjdk@21 21.0.13.1 |
| libvpx | `/opt/homebrew/opt/libvpx` |

Deployment target is 15.0 while building against the 26.1 SDK, so `-Werror=unguarded-availability-new` guards every API newer than 15.0.

## 2. Commands

| Command | rc | Wall |
|---|---:|---:|
| `bash scripts/check-requirements.sh` (re-run) | 0 | 2.2 s |
| framework res (inline in the runtime build) | built by `runtime/scripts/build.sh` | included in runtime build |
| `bash scripts/build_framework_res.sh --api 36 --tag android-16.0.0_r2` | 0 | 60.14 s |
| `CMAKE_EXPORT_COMPILE_COMMANDS=ON bash runtime/scripts/build.sh` | 0 | 1398 s |
| `bash scripts/build_launcher.sh` | 0 (log ends `RC=0`) | not recorded |

`check-requirements.sh` ended with:

```text
All required dependencies met.

Next: scripts/rebuild_and_run.sh
```

The runtime build built the framework resources from AOSP inline (this is part of the 1398 s). `scripts/build_framework_res.sh --api 36 --tag android-16.0.0_r2` was then also run explicitly after the build. It produced `thirdparty/framework-res/framework-res-api36.apk` (23M); its log, `/tmp/fwres36.log`, ends with `built: .../framework-res-api36.apk (23M)` and `RC=0`. Runtime build log lines 316-317:

```text
[build] platform resource apk not built yet; building it from AOSP (android-16.0.0_r2) ...
[build] staged bin/tools/framework-res.apk (FULL API-36 platform apk,  22M)
```

Runtime build tail (`/tmp/p1build-runtime.log`):

```text
[build] Done. Output:
  /Users/minhnt/Projects/Droidmac/runtime/build/bin/macapk-runtime
  /Users/minhnt/Projects/Droidmac/runtime/build/lib/android-framework.jar
  /Users/minhnt/Projects/Droidmac/runtime/build/lib/macapk-loader.jar
  /Users/minhnt/Projects/Droidmac/runtime/build/bin/macapk-translator
  /Users/minhnt/Projects/Droidmac/runtime/build/build-id.txt
```

## 3. Dependency discovery (runtime log, lines 337-338)

```text
-- Mac.apk: ANGLE found at /Users/minhnt/Projects/Droidmac/runtime/../thirdparty/angle-prebuilt (libs /Users/minhnt/Projects/Droidmac/runtime/../thirdparty/angle-prebuilt/lib)
-- Mac.apk: libvpx found at /opt/homebrew/opt/libvpx (static -- VP8/VP9 decode via MediaCodec)
```

## 4. Diagnostic counts

| Log | `grep -c 'warning:'` | `grep -c -E 'unguarded-availability\|is only available on macOS'` |
|---|---:|---:|
| `/tmp/p1build-runtime.log` (601 lines) | 139 | **0** |
| `/tmp/build_launcher2.log` (87 lines) | 27 | **0** |

Availability diagnostics: 0 in both logs. The warnings are not availability warnings (for example Java "Unsafe is internal proprietary API", and C++ deprecation warnings).

## 5. Compile commands

From `runtime/build/native/compile_commands.json`, trimmed to the relevant flags. Every command also has `-arch arm64`; none passes `-isysroot` or `-target`, so the floor comes from `-mmacosx-version-min=15.0`.

```text
cocoa_bridge.mm:      -DMACAPK_HAS_ANGLE=1 -DMACAPK_VERSION_STR="1.0.2404" -O2 -DNDEBUG -std=gnu++17 -arch arm64 -mmacosx-version-min=15.0 -Werror=unguarded-availability-new
native_methods.cpp:   -DMACAPK_HAS_ANGLE=1 -DMACAPK_VERSION_STR="1.0.2404" -O2 -DNDEBUG -std=gnu++17 -arch arm64 -mmacosx-version-min=15.0 -Werror=unguarded-availability-new
photos_bridge.mm:     -DMACAPK_HAS_ANGLE=1 -DMACAPK_VERSION_STR="1.0.2404" -O2 -DNDEBUG -std=gnu++17 -arch arm64 -mmacosx-version-min=15.0 -Werror=unguarded-availability-new -fobjc-arc
video_vp8_decode.mm:  -DMACAPK_HAS_ANGLE=1 -DMACAPK_VERSION_STR="1.0.2404" -O2 -DNDEBUG -std=gnu++17 -arch arm64 -mmacosx-version-min=15.0 -Werror=unguarded-availability-new
```

## 6. Bundle

Bundle: `build/Droidmac.app` (in `/Users/minhnt/Projects/Droidmac`).

```text
plutil -extract LSMinimumSystemVersion raw build/Droidmac.app/Contents/Info.plist  -> 15.0
plutil -extract CFBundleIconFile raw       build/Droidmac.app/Contents/Info.plist  -> AppIcon
Contents/Resources/AppIcon.icns exists (1492030 bytes)
codesign --verify --deep --strict build/Droidmac.app                               -> rc 0
```

This closes the deferred P0-ICON check: the plist names `AppIcon` and the icns file is present.

Launcher log tail (`/tmp/build_launcher2.log`):

```text
[5/5] Setting bundle metadata...
/Users/minhnt/Projects/Droidmac/build/Droidmac.app: replacing existing signature
  Sealed (ad-hoc): codesign --verify --deep --strict passes

Self-containment audit: PASS (zero external Mach-O dependencies)

Built: /Users/minhnt/Projects/Droidmac/build/Droidmac.app
RC=0
```

Rebuilt bundle (after the `stage_jre.sh` RPATH fix, `/tmp/build_launcher3.log`): `bash scripts/build_launcher.sh` exited 0, the log reports `Self-containment audit: PASS (zero external Mach-O dependencies)` and `Built: /Users/minhnt/Projects/Droidmac/build/Droidmac.app`. `otool -l build/Droidmac.app/Contents/Resources/jre/lib/libjpeg.8.dylib` now shows a single LC_RPATH, `@loader_path/.` (no `/opt/homebrew`), and `codesign --verify --deep --strict build/Droidmac.app` returns rc 0.

Extended audit (P1-AUDIT): `bash scripts/audit_bundle_deps.sh build/Droidmac.app` returns rc 0. It inspected 66 Mach-O files and ended `PASS: zero non-system, non-@rpath/@loader_path/@executable_path paths found.` Two negative checks on temporary copies of the bundle (since deleted) both returned rc 1:

- `libjpeg.8.dylib` restamped with `vtool -set-build-version macos 26.0 26.0` and re-signed: the audit printed `FAIL: minos 26.0 exceeds allowed 15.0` for that file.
- `libawt_lwawt.dylib` with its `@rpath/libawt.dylib` dependency changed to `/opt/homebrew/opt/fake/lib/libfake.dylib` and re-signed: the audit printed `EXTERNAL: /opt/homebrew/opt/fake/lib/libfake.dylib` under that file.

## 7. Build fixes required on Xcode 26

One root cause appeared in three scripts. Running `codesign --remove-signature` before `install_name_tool` leaves `__LINKEDIT` in a layout that `install_name_tool` rejects:

```text
install_name_tool: fatal error: file not in an order that can be processed (link edit information does not fill the __LINKEDIT segment): .../runtime/build/native/libvulkan.dylib
```

The fix in each script was to drop the pre-strip. Each script still re-signs ad-hoc afterwards.

- `scripts/stage_angle_vulkan.sh`: Droidmac commit 683a6e1.
- `scripts/stage_jre.sh:236`: comment records the removal; Pass 2 re-signs ad-hoc (commit 721e50b).
- `scripts/relink_bundle_deps.sh`: the `unsign_before_edit` helper is now a no-op (`:`), and the direct strips for capstone, libpng and macapk-runtime are removed (commit 721e50b).

This is pre-existing upstream behavior on Xcode 26 and is unrelated to the 15.0 floor.

A separate fix: `scripts/stage_jre.sh` now deletes any LC_RPATH under `/opt/homebrew`, `/usr/local/Cellar` or `/usr/local/opt` from each JRE closure dylib it copies. The extended audit (P1-AUDIT) found it: `libjpeg.8.dylib` carried the LC_RPATH `/opt/homebrew/Cellar/jpeg-turbo/3.2.1/lib`. The old self-containment audit missed it because it checked only load paths, not LC_RPATH entries.

## 8. Out-of-scope availability fixes

None. Count: 0.

## Paths root verification (P1-PATHS-VERIFY, AC-4)

The three components that resolve the Droidmac support root were run from one debug build and compared with `debug/paths_root_check.sh`.

Debug build, in a separate directory (the release `build/Droidmac.app` was not touched):

```text
MACAPK_DEBUG_BUILD=1 MACAPK_BUILD_DIR=/tmp/droidmac-debug bash scripts/build_launcher.sh   -> RC=0
Self-containment audit: PASS (zero external Mach-O dependencies)
Built: /tmp/droidmac-debug/Droidmac.app
```

APK: `/Users/minhnt/Projects/draft-showdown/raylib/build/android/DraftShowdown-debug.apk` (local, own build). The runtime payload was staged with `macapk-installhelper runtime-install` (rc 0) and the stub was installed headlessly, both from the debug bundle with `MACAPK_PATHS_DEBUG=1` set:

```text
/tmp/droidmac-debug/Droidmac.app/Contents/bin/macapk-installhelper install --apk <DraftShowdown-debug.apk> --no-ui --json
{"bundlePath":"/Applications/Draft-Showdown.app","package":"com.questlab.draftshowdown.raylib","status":"success","versionCode":"8","wasUpdate":"false"}
```

Then the stub (`/Applications/Draft-Showdown.app/Contents/MacOS/Draft-Showdown`, output to `/tmp/paths-stub.log`) and the launcher (`/tmp/droidmac-debug/Droidmac.app/Contents/MacOS/MacApk`, output to `/tmp/paths-launcher.log`) were started with `MACAPK_PATHS_DEBUG=1`. The Java line is printed by `KeyBindProfiles.profilesDir()` to stderr of the runtime process, which the stub exec'd in place, so it lands in the stub log. `/tmp/paths-java.log` is that one line, extracted with grep.

The three lines:

```text
[paths] component=launcher root=/Users/minhnt/Library/Application Support/Droidmac
[MacApkAppStub] [paths] component=stub root=/Users/minhnt/Library/Application Support/Droidmac/runtime
[paths] component=java root=/Users/minhnt/Library/Application Support/Droidmac/keybinds
```

Checker:

```text
bash debug/paths_root_check.sh /tmp/paths-launcher.log /tmp/paths-stub.log /tmp/paths-java.log
Droidmac path roots agree: /Users/minhnt/Library/Application Support/Droidmac
rc=0
```

Side observation, unrelated to paths: after the Java line the raylib game crashed with SIGSEGV at pc=0x0 in `loadNativeCode_native` (hs_err log `~/Library/Logs/macapk/hs_err_pid24644.log`). The stub had already exited when it was checked.

Cleanup. The launcher was killed (pid 44037); no stub or runtime process remained. `/Applications/Draft-Showdown.app` was deleted and the registry row removed with `macapk-installhelper uninstall --package com.questlab.draftshowdown.raylib`. Left in place under `~/Library/Application Support/Droidmac`: `keybinds/` (HCR.json), `run/`, `runtime/` (staged runtime), `staging/`, `install.lock`, `installed_apps.json`, `runtime.lock`. Also created: `~/Library/Application Support/MacApk/com.questlab.draftshowdown.raylib/` and `~/Library/Logs/macapk/{hs_err_pid24644.log,install.log}`.
