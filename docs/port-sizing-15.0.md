# macOS 15.0 port sizing

This records the existing sizing run from the planning phase. No source files were changed and the measurement was not rerun for this document.

## Host and toolchain

- CMake: `/opt/homebrew/bin/cmake` (version 4.5.2; installed with `brew install cmake`).
- Metal compiler: `/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/metal` (`xcrun -f metal`).

## Swift typecheck at macOS 15.0

The four `build_launcher.sh` compile groups were checked with Swift target `arm64-apple-macos15.0`. All four logs are empty, so each group had zero diagnostics/errors:

| Build group | Result |
| --- | ---: |
| Launcher | 0 errors |
| App stub | 0 errors |
| Install helper | 0 errors |
| Location helper | 0 errors |

The typecheck command form was `swiftc -typecheck -target arm64-apple-macos15.0` followed by each group’s source files, using the launcher, app-stub, install-helper, and location-helper source groups in `scripts/build_launcher.sh`. The saved evidence is `swift-launcher.log`, `swift-appstub.log`, `swift-installhelper.log`, and `swift-location.log` (each 0 bytes). The normal build script uses `swiftc` link commands rather than typecheck commands.

## Runtime clang syntax pass

The saved per-file runner command was:

```sh
xcrun clang -fsyntax-only -mmacosx-version-min=15.0 -Werror=unguarded-availability-new -arch arm64 $DEF $INC "${LANG_[@]}" "$f"
```

The runner set `$DEF` to `-DMACAPK_VERSION_STR="\"1.0.2404\""`, `$INC` to `-Iinclude -I/opt/homebrew/opt/openjdk@21/include -I/opt/homebrew/opt/openjdk@21/include/darwin -I/opt/homebrew/opt/capstone/include -I/opt/homebrew/opt/libpng/include -Itranslator/include -Itranslator/src/arm32rc`, and selected Objective-C++, C++, Objective-C, or C mode from the file extension. The exact command setup is in the saved `compile_one.sh` and `run_one.sh` logs/scripts.

The saved `runtime.log` contains 79 source results: 71 passed and 8 returned errors under this baseline command. One is an availability issue: `runtime/src/photos_bridge.mm:261,264` uses `PHAssetResource.contentType`, introduced in macOS 26.0. Other baseline errors are build-mode or missing-include/feature-flag failures, not additional diagnosed availability issues. Per-file outcomes:

| Source | Result |
| --- | --- |
| `runtime/src/angle_glue.cpp` | pass |
| `runtime/src/apk_native_exec.cpp` | pass |
| `runtime/src/apk_unpacker.cpp` | pass |
| `runtime/src/app_native_stub.cpp` | pass |
| `runtime/src/app_process_group.cpp` | pass |
| `runtime/src/applink_window.mm` | pass |
| `runtime/src/audio_backend.mm` | pass |
| `runtime/src/audio_input.mm` | pass |
| `runtime/src/audio_vorbis_decode.mm` | pass |
| `runtime/src/binder_mach.cpp` | pass |
| `runtime/src/bluetooth_bridge.mm` | pass |
| `runtime/src/bluetooth_peripheral_bridge.mm` | error |
| `runtime/src/camera_capture.mm` | pass |
| `runtime/src/clipboard_bridge.mm` | pass |
| `runtime/src/cocoa_bridge.mm` | error |
| `runtime/src/document_picker.mm` | pass |
| `runtime/src/gamecontroller_bridge.mm` | error |
| `runtime/src/gles_bridge.cpp` | pass |
| `runtime/src/gms_signin.mm` | pass |
| `runtime/src/host_fonts.cpp` | pass |
| `runtime/src/icu_host_bridge.cpp` | pass |
| `runtime/src/jit_wx_guard.cpp` | pass |
| `runtime/src/jvm_loader.cpp` | pass |
| `runtime/src/location_bridge.mm` | pass |
| `runtime/src/main.cpp` | pass |
| `runtime/src/media_decode.mm` | pass |
| `runtime/src/media_video.mm` | pass |
| `runtime/src/native_host_proxy.cpp` | pass |
| `runtime/src/native_linker.cpp` | pass |
| `runtime/src/native_methods.cpp` | error |
| `runtime/src/native_os.cpp` | pass |
| `runtime/src/native_sqlite.cpp` | pass |
| `runtime/src/nowplaying_bridge.mm` | pass |
| `runtime/src/photos_bridge.mm` | error |
| `runtime/src/proxy_settings.mm` | pass |
| `runtime/src/screen_camera.mm` | pass |
| `runtime/src/skia_metal_bridge.mm` | pass |
| `runtime/src/user_verification_bridge.mm` | pass |
| `runtime/src/video_caps_probe.mm` | pass |
| `runtime/src/video_toolbox.mm` | pass |
| `runtime/src/video_vp8_decode.mm` | error |
| `runtime/src/video_vp9_decode.mm` | error |
| `runtime/src/wallpaper_bridge.mm` | pass |
| `runtime/src/webview_bridge.mm` | error |
| `runtime/src/window_policy.cpp` | pass |
| `runtime/src/window_traits.cpp` | pass |
| `translator/src/arm32_lifter.cpp` | pass |
| `translator/src/arm32rc/a64_emit_test.cpp` | pass |
| `translator/src/arm32rc/a64_emit.cpp` | pass |
| `translator/src/arm32rc/arm32rc_driver.cpp` | pass |
| `translator/src/arm32rc/macho_link.cpp` | pass |
| `translator/src/arm32rc/regmap.cpp` | pass |
| `translator/src/arm32rc/xlat_core.cpp` | pass |
| `translator/src/arm32rc/xlat_mem.cpp` | pass |
| `translator/src/arm32rc/xlat_simd.cpp` | pass |
| `translator/src/arm64_macho_emit.cpp` | pass |
| `translator/src/arm64_native.cpp` | pass |
| `translator/src/arm64_pack.cpp` | pass |
| `translator/src/bionic_shim_arm32_link.cpp` | pass |
| `translator/src/bionic_shim_arm32.cpp` | pass |
| `translator/src/bionic_shim_binder_ndk.cpp` | pass |
| `translator/src/bionic_shim_cacerts.cpp` | pass |
| `translator/src/bionic_shim_elfexec.cpp` | pass |
| `translator/src/bionic_shim_forkwatch.cpp` | pass |
| `translator/src/bionic_shim_gles1.cpp` | pass |
| `translator/src/bionic_shim_jni_bare.cpp` | pass |
| `translator/src/bionic_shim_jni_cxxwrap.cpp` | pass |
| `translator/src/bionic_shim_nativeactivity.cpp` | pass |
| `translator/src/bionic_shim_sensors.cpp` | pass |
| `translator/src/bionic_shim_sigchain.cpp` | pass |
| `translator/src/bionic_shim_signal.cpp` | pass |
| `translator/src/bionic_shim_vulkan.cpp` | pass |
| `translator/src/bionic_shim.cpp` | pass |
| `translator/src/elf_reader.cpp` | pass |
| `translator/src/elf64_reader.cpp` | pass |
| `translator/src/elfexec_main.cpp` | pass |
| `translator/src/main.cpp` | pass |
| `translator/src/media_ndk.cpp` | pass |
| `translator/src/pairip_minikin_graph.cpp` | pass |

## Flag-gap baseline failures

These four failed in the original sizing run because its command omitted required build flags/includes. Their corrected results are recorded below:

- `runtime/src/cocoa_bridge.mm` and `runtime/src/native_methods.cpp`: enable ANGLE with `-DMACAPK_HAS_ANGLE=1` and add the ANGLE include path.
- `runtime/src/video_vp8_decode.mm` and `runtime/src/video_vp9_decode.mm`: add the libvpx include path.

The other baseline errors (`bluetooth_peripheral_bridge.mm`, `gamecontroller_bridge.mm`, and `webview_bridge.mm`) are Objective-C ARC/weak-reference build-mode errors in this syntax-only invocation. They are included in the 8 failures above and must not be read as macOS 15 availability findings.

## Follow-ups

- `P1-AVAIL-PHOTOS`: guard/fallback for the macOS 26.0 Photos `contentType` API and repeat the availability check.
- `P1-AVAIL-GATED`: complete; all four flag-gap files pass with their real ANGLE/libvpx inputs (results below).

## Flag-gap files (P1-AVAIL-GATED)

The four baseline failures were rerun with the feature flags and headers used by
`runtime/CMakeLists.txt`: ANGLE uses `thirdparty/angle-prebuilt/include` with
`MACAPK_HAS_ANGLE=1`, and libvpx uses `/opt/homebrew/opt/libvpx/include`.
All four passed without diagnostics. Because there were no availability errors,
no source guards or fallback behavior were needed.

The exact per-file commands, run from `runtime/`, were:

```sh
BASE=(-fsyntax-only -mmacosx-version-min=15.0 -Werror=unguarded-availability-new -arch arm64 '-DMACAPK_VERSION_STR="1.0.2404"' -Iinclude -I/opt/homebrew/opt/openjdk@21/include -I/opt/homebrew/opt/openjdk@21/include/darwin -I/opt/homebrew/opt/capstone/include -I/opt/homebrew/opt/libpng/include -Itranslator/include -Itranslator/src/arm32rc)
xcrun clang "${BASE[@]}" -DMACAPK_HAS_ANGLE=1 -I../thirdparty/angle-prebuilt/include -x objective-c++ -std=c++17 src/cocoa_bridge.mm
xcrun clang "${BASE[@]}" -DMACAPK_HAS_ANGLE=1 -I../thirdparty/angle-prebuilt/include -x c++ -std=c++17 src/native_methods.cpp
xcrun clang "${BASE[@]}" -I/opt/homebrew/opt/libvpx/include -x objective-c++ -std=c++17 src/video_vp8_decode.mm
xcrun clang "${BASE[@]}" -I/opt/homebrew/opt/libvpx/include -x objective-c++ -std=c++17 src/video_vp9_decode.mm
```

| Source | Before errors | After errors | Availability errors before/after | Guards added |
| --- | ---: | ---: | ---: | --- |
| `runtime/src/cocoa_bridge.mm` | 0 | 0 | 0 / 0 | none |
| `runtime/src/native_methods.cpp` | 0 | 0 | 0 / 0 | none |
| `runtime/src/video_vp8_decode.mm` | 0 | 0 | 0 / 0 | none |
| `runtime/src/video_vp9_decode.mm` | 0 | 0 | 0 / 0 | none |

Before counts are from the initial corrected flag-gap run; after counts are
from the post-document-edit verification rerun. The earlier baseline failures
were missing-flag/include failures.
