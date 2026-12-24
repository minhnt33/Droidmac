# Runtime variant consumers before Phase 2

```sh
rg -n --hidden -g '!.git' -g '!build/' -g '!runtime/build/' -g '!thirdparty/' -g '!docs/variant-consumers.md' -e 'macapk-runtime' -e 'macapk-elfexec' . | wc -l
```

Run from the repository root at commit `3073d30` (later Phase 2 commits add
consumers, so HEAD returns more). The search found **281 matching lines**, counting each line once,
even when it names both binaries. The search includes hidden files and
respects ignore rules. It excludes Git metadata, generated build directories
(including the runtime build), vendored thirdparty trees and this inventory
so that documenting a reference cannot create another hit.

The 54 files contain **228 unchanged**, **47 staged-canonical** and
**6 selector** lines. These are pre-change locations. The plan's 233 lines
in 48 files reflect the earlier snapshot.

- **unchanged** covers comments, messages, shared build targets and consumers
  that can keep a canonical name. A comment describing the old search order
  may need updating alongside its implementation.
- **staged-canonical** covers production, copying, permissions, signing and
  checks of the payload. Ship both pairs. For legacy, copy
  `Resources/macapk-runtime-legacy` and `bin/macapk-elfexec-legacy` to
  `Resources/macapk-runtime` and `bin/macapk-elfexec` in Application Support.
  Modern uses the unsuffixed sources.
- **selector** identifies executable resolution, including inputs and the
  final staged lookup. Only `RuntimeInstall` should choose a variant.
  Running a legacy binary directly from the bundle could pick up the
  adjacent modern helper.

## CONTEXT §2c cross-check

Row numbers below refer to the file named in each entry. Indirect sites
explain how the literal reaches a consumer and do not add to the count.

| Place | Class | Inventory rows and implications |
| --- | --- | --- |
| Build and map | staged-canonical | `runtime/scripts/build.sh:378,404,458,542–543,555,688,699` cover build, ditto, signing and destination mapping. |
| Bundle both pairs | staged-canonical | `scripts/build_launcher.sh:37,358–360,480–483` cover the input, copies and modes near the plan's 356 and 479. |
| Relink and re-sign | staged-canonical | `scripts/relink_bundle_deps.sh:202` feeds the edits at 215–256, including the check near 255. `scripts/build_dist.sh:256–261,393,402,415–417` edit and sign the final payload. Relink, stamp, assert, then sign. Audit the finished bundle for SDK 12.0 on legacy and 26 on modern. |
| Signing and parity checks | staged-canonical | `debug/entitlements_check.sh:13` and `debug/dist_parity.sh:54` must cover both pairs. |
| Freshness checks | staged-canonical | `debug/staleness.sh:358,361,366,398–399,432–433,509,514–515,519` compare each variant to its own inputs and output. |
| Direct launcher runs | selector | `launcher/MacApkLauncherApp.swift:389,392` feed `runtimePath()` at 1121–1136. Route peek (1396–1402), GMS (1754–1755) and APK extraction (6020–6023) through staging and `launcher/InstallCore.swift:5596,5599`. |
| Staging and state | staged-canonical | `launcher/InstallCore.swift:5615,5627,5744,5756,5758,5882` feed source checks, freshness (5936–5945), chmod (6002–6006), copy (6022–6029), post-stage verification (6174–6179) and uninstall (6257–6265). Map the source consistently and keep the destination fixed. |
| Sealed apps and process names | unchanged | `launcher/AppStubMain.swift:692` is commentary. The stub stages at 802. Keep the sealed link at `launcher/BundleGenerator.swift:402` and process checks at `launcher/InstallCore.swift:6390,6505,7135` and `scripts/rebuild_and_run.sh:122`. |
| Helper lookup | unchanged | `runtime/src/apk_native_exec.cpp:146,148` and `runtime/translator/src/bionic_shim_forkwatch.cpp:123,145` keep canonical names. See the directory resolution at `runtime/src/main.cpp:1432–1441` and helper search at `runtime/src/apk_native_exec.cpp:469–475`. |

### Additional consumers and indirect checks

| Beyond the change list | Class | Evidence |
| --- | --- | --- |
| Install CLI | selector | `launcher/InstallHelperMain.swift:587,588` search beside the helper. The call at 414 can bypass launcher routing. Use the same staged resolution for guest-capable work. The parent check at 1082 keeps the canonical name. |
| Symbol scanning | unchanged | `runtime/translator/src/main.cpp:1395,1413` inspect exports without launching the runtime. The CMake rows below describe the shared targets used to build the binaries. |
| Broker input | unchanged | `runtime/java/com/macapk/loader/SystemServer.java:80` documents a development override read at 350. This comment alone cannot establish whether the broker loads guest code. |
| Other references | unchanged | The remaining rows cover documentation, notices, diagnostics, build metadata, process identity and comments. |

Three related checks depend on code without a literal match.

- In `launcher/InstallCore.swift:5854`, include variant and OS build in
  freshness so a flip triggers one restage. Include variant in the
  dequarantine marker at 5568–5574 and refresh the timestamp the stub reads
  at `launcher/AppStubMain.swift:1384–1389`.
- Keep `MACAPK_RUNTIME_ROOT` isolated through
  `launcher/InstallCore.swift:6313–6323`. A failed override lookup must
  not silently launch the bundled binary.
- At `runtime/src/apk_native_exec.cpp:393–395`, equal file sizes can hide
  a helper change. Compare bytes or verify the helper's own variant and
  build identity before reusing the installed copy.

## Per-file counts

| File | Hits | Class counts |
| --- | ---: | --- |
| `BUILDING.md` | 1 | unchanged 1 |
| `THIRD_PARTY_NOTICES.txt` | 2 | unchanged 2 |
| `debug/applock.sh` | 3 | unchanged 3 |
| `debug/build_java_only.sh` | 1 | unchanged 1 |
| `debug/dist_parity.sh` | 2 | unchanged 1, staged-canonical 1 |
| `debug/entitlements_check.sh` | 3 | unchanged 2, staged-canonical 1 |
| `debug/jdk25_select.sh` | 1 | unchanged 1 |
| `debug/staleness.sh` | 31 | unchanged 20, staged-canonical 11 |
| `docs/build-15.8.md` | 2 | unchanged 2 |
| `docs/x18-spike-verdict.md` | 4 | unchanged 4 |
| `launcher/AppStubMain.swift` | 6 | unchanged 6 |
| `launcher/BundleGenerator.swift` | 1 | unchanged 1 |
| `launcher/InstallCore.swift` | 24 | unchanged 16, selector 2, staged-canonical 6 |
| `launcher/InstallHelperMain.swift` | 7 | unchanged 5, selector 2 |
| `launcher/MacApkLauncherApp.swift` | 17 | selector 2, unchanged 15 |
| `launcher/SystemBrokerMain.c` | 1 | unchanged 1 |
| `runtime/CMakeLists.txt` | 33 | unchanged 33 |
| `runtime/include/macapk/apk_native_exec.h` | 3 | unchanged 3 |
| `runtime/include/macapk/app_process_group.h` | 1 | unchanged 1 |
| `runtime/include/macapk/camera_capture.h` | 1 | unchanged 1 |
| `runtime/include/macapk/gms_signin.h` | 1 | unchanged 1 |
| `runtime/java/com/macapk/gms/GmsCli.java` | 1 | unchanged 1 |
| `runtime/java/com/macapk/gms/GmsStore.java` | 1 | unchanged 1 |
| `runtime/java/com/macapk/loader/AppClassLoader.java` | 3 | unchanged 3 |
| `runtime/java/com/macapk/loader/Boot.java` | 1 | unchanged 1 |
| `runtime/java/com/macapk/loader/NativeCocoa.java` | 1 | unchanged 1 |
| `runtime/java/com/macapk/loader/PresentedSdk.java` | 1 | unchanged 1 |
| `runtime/java/com/macapk/loader/SystemServer.java` | 1 | unchanged 1 |
| `runtime/macapk-runtime-info.plist` | 1 | unchanged 1 |
| `runtime/scripts/build.sh` | 18 | unchanged 10, staged-canonical 8 |
| `runtime/scripts/build_ids.py` | 1 | unchanged 1 |
| `runtime/src/apk_native_exec.cpp` | 3 | unchanged 3 |
| `runtime/src/apk_unpacker.cpp` | 2 | unchanged 2 |
| `runtime/src/app_process_group.cpp` | 1 | unchanged 1 |
| `runtime/src/cocoa_bridge.mm` | 3 | unchanged 3 |
| `runtime/src/jvm_loader.cpp` | 1 | unchanged 1 |
| `runtime/src/main.cpp` | 4 | unchanged 4 |
| `runtime/translator/CMakeLists.txt` | 6 | unchanged 6 |
| `runtime/translator/src/arm32rc/macho_link.h` | 1 | unchanged 1 |
| `runtime/translator/src/arm64_native.cpp` | 3 | unchanged 3 |
| `runtime/translator/src/bionic_shim.cpp` | 10 | unchanged 10 |
| `runtime/translator/src/bionic_shim_elfexec.cpp` | 3 | unchanged 3 |
| `runtime/translator/src/bionic_shim_forkwatch.cpp` | 6 | unchanged 6 |
| `runtime/translator/src/elfexec_main.cpp` | 4 | unchanged 4 |
| `runtime/translator/src/forkwatch_watcher.h` | 1 | unchanged 1 |
| `runtime/translator/src/main.cpp` | 8 | unchanged 8 |
| `scripts/build_dist.sh` | 14 | staged-canonical 11, unchanged 3 |
| `scripts/build_launcher.sh` | 13 | staged-canonical 8, unchanged 5 |
| `scripts/gen_third_party_notices.sh` | 3 | unchanged 3 |
| `scripts/rebuild_and_run.sh` | 4 | unchanged 4 |
| `scripts/relink_bundle_deps.sh` | 14 | unchanged 13, staged-canonical 1 |
| `scripts/stage_framework_res.sh` | 1 | unchanged 1 |
| `scripts/stage_jre.sh` | 1 | unchanged 1 |
| `scripts/stage_shared_runtime.sh` | 1 | unchanged 1 |

## Matching lines

| File:line | Class | Role |
| --- | --- | --- |
| `BUILDING.md:83` | unchanged | Documentation or attribution. |
| `THIRD_PARTY_NOTICES.txt:2853` | unchanged | Documentation or attribution. |
| `THIRD_PARTY_NOTICES.txt:2892` | unchanged | Documentation or attribution. |
| `debug/applock.sh:6` | unchanged | Comment. |
| `debug/applock.sh:172` | unchanged | Comment. |
| `debug/applock.sh:191` | unchanged | Comment. |
| `debug/build_java_only.sh:6` | unchanged | Comment. |
| `debug/dist_parity.sh:45` | unchanged | Comment. |
| `debug/dist_parity.sh:54` | staged-canonical | Audit both packaged pairs. |
| `debug/entitlements_check.sh:5` | unchanged | Comment. |
| `debug/entitlements_check.sh:11` | unchanged | Comment. |
| `debug/entitlements_check.sh:13` | staged-canonical | Check both variants by default. Preserve explicit file checks. |
| `debug/jdk25_select.sh:28` | unchanged | Comment. |
| `debug/staleness.sh:47` | unchanged | Comment. |
| `debug/staleness.sh:48` | unchanged | Comment. |
| `debug/staleness.sh:85` | unchanged | Comment. |
| `debug/staleness.sh:86` | unchanged | Comment. |
| `debug/staleness.sh:141` | unchanged | Comment. |
| `debug/staleness.sh:143` | unchanged | Comment. |
| `debug/staleness.sh:154` | unchanged | Comment. |
| `debug/staleness.sh:156` | unchanged | Comment. |
| `debug/staleness.sh:170` | unchanged | Comment. |
| `debug/staleness.sh:325` | unchanged | Shared source set and CMake target name. |
| `debug/staleness.sh:326` | unchanged | Shared source set and CMake target name. |
| `debug/staleness.sh:327` | unchanged | Shared source set and CMake target name. |
| `debug/staleness.sh:358` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:361` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:362` | unchanged | Diagnostic or display text. |
| `debug/staleness.sh:364` | unchanged | Diagnostic or display text. |
| `debug/staleness.sh:366` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:398` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:399` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:402` | unchanged | Diagnostic or display text. |
| `debug/staleness.sh:404` | unchanged | Diagnostic or display text. |
| `debug/staleness.sh:432` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:433` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:435` | unchanged | Diagnostic or display text. |
| `debug/staleness.sh:437` | unchanged | Diagnostic or display text. |
| `debug/staleness.sh:509` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:514` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:515` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:519` | staged-canonical | Compare corresponding build and bundle artifacts for each variant. |
| `debug/staleness.sh:531` | unchanged | Comment. |
| `debug/staleness.sh:699` | unchanged | Comment. |
| `docs/build-15.8.md:48` | unchanged | Documentation or attribution. |
| `docs/build-15.8.md:127` | unchanged | Documentation or attribution. |
| `docs/x18-spike-verdict.md:93` | unchanged | Documentation or attribution. |
| `docs/x18-spike-verdict.md:97` | unchanged | Documentation or attribution. |
| `docs/x18-spike-verdict.md:104` | unchanged | Documentation or attribution. |
| `docs/x18-spike-verdict.md:112` | unchanged | Documentation or attribution. |
| `launcher/AppStubMain.swift:60` | unchanged | Comment. |
| `launcher/AppStubMain.swift:692` | unchanged | Comment. |
| `launcher/AppStubMain.swift:1231` | unchanged | Comment. |
| `launcher/AppStubMain.swift:1232` | unchanged | Comment. |
| `launcher/AppStubMain.swift:1255` | unchanged | Comment. |
| `launcher/AppStubMain.swift:1272` | unchanged | Comment. |
| `launcher/BundleGenerator.swift:402` | unchanged | Sealed link targets the fixed staged path. |
| `launcher/InstallCore.swift:5485` | unchanged | Comment. |
| `launcher/InstallCore.swift:5490` | unchanged | Comment. |
| `launcher/InstallCore.swift:5513` | unchanged | Comment. |
| `launcher/InstallCore.swift:5596` | selector | Resolve the canonical executable in the override or shared tree. |
| `launcher/InstallCore.swift:5599` | selector | Resolve the canonical executable in the override or shared tree. |
| `launcher/InstallCore.swift:5615` | staged-canonical | Map selected source to canonical payload key. |
| `launcher/InstallCore.swift:5627` | staged-canonical | Map selected source to canonical payload key. |
| `launcher/InstallCore.swift:5684` | unchanged | Comment. |
| `launcher/InstallCore.swift:5744` | staged-canonical | Map selected source to canonical payload key. |
| `launcher/InstallCore.swift:5756` | staged-canonical | Restore selected source mode and disable both on uninstall. |
| `launcher/InstallCore.swift:5758` | staged-canonical | Restore selected source mode and disable both on uninstall. |
| `launcher/InstallCore.swift:5788` | unchanged | Comment. |
| `launcher/InstallCore.swift:5798` | unchanged | Bundle discovery by existence. Both variants ship together. |
| `launcher/InstallCore.swift:5836` | unchanged | Comment. |
| `launcher/InstallCore.swift:5881` | unchanged | Installed state tests the fixed staged destination. |
| `launcher/InstallCore.swift:5882` | staged-canonical | Check source executable state across variants. |
| `launcher/InstallCore.swift:5908` | unchanged | Comment. |
| `launcher/InstallCore.swift:6078` | unchanged | Comment. |
| `launcher/InstallCore.swift:6179` | unchanged | Diagnostic or display text. |
| `launcher/InstallCore.swift:6390` | unchanged | Match live processes by canonical basename. |
| `launcher/InstallCore.swift:6419` | unchanged | Comment. |
| `launcher/InstallCore.swift:6505` | unchanged | Match live processes by canonical basename. |
| `launcher/InstallCore.swift:7120` | unchanged | Comment. |
| `launcher/InstallCore.swift:7135` | unchanged | Match live processes by canonical basename. |
| `launcher/InstallHelperMain.swift:416` | unchanged | Diagnostic or display text. |
| `launcher/InstallHelperMain.swift:587` | selector | Helper executable candidate for install. |
| `launcher/InstallHelperMain.swift:588` | selector | Helper executable candidate for install. |
| `launcher/InstallHelperMain.swift:709` | unchanged | Diagnostic or display text. |
| `launcher/InstallHelperMain.swift:1039` | unchanged | Comment. |
| `launcher/InstallHelperMain.swift:1052` | unchanged | Comment. |
| `launcher/InstallHelperMain.swift:1082` | unchanged | Parent identity guard. |
| `launcher/MacApkLauncherApp.swift:389` | selector | Input to runtimePath() search. |
| `launcher/MacApkLauncherApp.swift:392` | selector | Input to runtimePath() search. |
| `launcher/MacApkLauncherApp.swift:802` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:1114` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:1118` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:1720` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:2330` | unchanged | Diagnostic or display text. |
| `launcher/MacApkLauncherApp.swift:3255` | unchanged | Diagnostic or display text. |
| `launcher/MacApkLauncherApp.swift:3519` | unchanged | Diagnostic or display text. |
| `launcher/MacApkLauncherApp.swift:3802` | unchanged | Diagnostic or display text. |
| `launcher/MacApkLauncherApp.swift:4121` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:4207` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:4352` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:4385` | unchanged | Comment. |
| `launcher/MacApkLauncherApp.swift:4423` | unchanged | Diagnostic or display text. |
| `launcher/MacApkLauncherApp.swift:6365` | unchanged | Diagnostic or display text. |
| `launcher/MacApkLauncherApp.swift:7395` | unchanged | Diagnostic or display text. |
| `launcher/SystemBrokerMain.c:6` | unchanged | Comment. |
| `runtime/CMakeLists.txt:74` | unchanged | Comment. |
| `runtime/CMakeLists.txt:79` | unchanged | Comment. |
| `runtime/CMakeLists.txt:123` | unchanged | Comment. |
| `runtime/CMakeLists.txt:245` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:261` | unchanged | Comment. |
| `runtime/CMakeLists.txt:266` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:267` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:275` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:279` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:280` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:281` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:290` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:292` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:294` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:297` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:300` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:302` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:304` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:308` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:311` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:314` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:324` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:327` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:351` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:353` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:378` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:381` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:382` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:384` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:396` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:453` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:454` | unchanged | Shared build target or link input. |
| `runtime/CMakeLists.txt:457` | unchanged | Shared build target or link input. |
| `runtime/include/macapk/apk_native_exec.h:8` | unchanged | Comment. |
| `runtime/include/macapk/apk_native_exec.h:28` | unchanged | Comment. |
| `runtime/include/macapk/apk_native_exec.h:29` | unchanged | Comment. |
| `runtime/include/macapk/app_process_group.h:28` | unchanged | Comment. |
| `runtime/include/macapk/camera_capture.h:32` | unchanged | Comment. |
| `runtime/include/macapk/gms_signin.h:4` | unchanged | Comment. |
| `runtime/java/com/macapk/gms/GmsCli.java:229` | unchanged | Diagnostic or display text. |
| `runtime/java/com/macapk/gms/GmsStore.java:21` | unchanged | Comment. |
| `runtime/java/com/macapk/loader/AppClassLoader.java:2804` | unchanged | Comment. |
| `runtime/java/com/macapk/loader/AppClassLoader.java:2808` | unchanged | Comment. |
| `runtime/java/com/macapk/loader/AppClassLoader.java:2829` | unchanged | Diagnostic or display text. |
| `runtime/java/com/macapk/loader/Boot.java:4187` | unchanged | Comment. |
| `runtime/java/com/macapk/loader/NativeCocoa.java:168` | unchanged | Comment. |
| `runtime/java/com/macapk/loader/PresentedSdk.java:115` | unchanged | Comment. |
| `runtime/java/com/macapk/loader/SystemServer.java:80` | unchanged | Comment. |
| `runtime/macapk-runtime-info.plist:5` | unchanged | Comment. |
| `runtime/scripts/build.sh:6` | unchanged | Comment. |
| `runtime/scripts/build.sh:378` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:404` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:458` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:459` | unchanged | Diagnostic or display text. |
| `runtime/scripts/build.sh:482` | unchanged | Comment. |
| `runtime/scripts/build.sh:538` | unchanged | Comment. |
| `runtime/scripts/build.sh:542` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:543` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:544` | unchanged | Comment. |
| `runtime/scripts/build.sh:551` | unchanged | Comment. |
| `runtime/scripts/build.sh:555` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:556` | unchanged | Diagnostic or display text. |
| `runtime/scripts/build.sh:660` | unchanged | Comment. |
| `runtime/scripts/build.sh:668` | unchanged | Comment. |
| `runtime/scripts/build.sh:688` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:699` | staged-canonical | Produce, sign and map both payloads. |
| `runtime/scripts/build.sh:842` | unchanged | Diagnostic or display text. |
| `runtime/scripts/build_ids.py:136` | unchanged | Comment. |
| `runtime/src/apk_native_exec.cpp:146` | unchanged | Stable sidecar and helper names. |
| `runtime/src/apk_native_exec.cpp:148` | unchanged | Stable sidecar and helper names. |
| `runtime/src/apk_native_exec.cpp:422` | unchanged | Diagnostic or display text. |
| `runtime/src/apk_unpacker.cpp:2123` | unchanged | Comment. |
| `runtime/src/apk_unpacker.cpp:3705` | unchanged | Comment. |
| `runtime/src/app_process_group.cpp:40` | unchanged | Match the canonical helper process. |
| `runtime/src/cocoa_bridge.mm:322` | unchanged | Comment. |
| `runtime/src/cocoa_bridge.mm:4051` | unchanged | Comment. |
| `runtime/src/cocoa_bridge.mm:4094` | unchanged | Comment. |
| `runtime/src/jvm_loader.cpp:468` | unchanged | Comment. |
| `runtime/src/main.cpp:2197` | unchanged | Comment. |
| `runtime/src/main.cpp:2601` | unchanged | Comment. |
| `runtime/src/main.cpp:3121` | unchanged | Comment. |
| `runtime/src/main.cpp:3696` | unchanged | Comment. |
| `runtime/translator/CMakeLists.txt:75` | unchanged | Comment. |
| `runtime/translator/CMakeLists.txt:148` | unchanged | Comment. |
| `runtime/translator/CMakeLists.txt:273` | unchanged | Comment. |
| `runtime/translator/CMakeLists.txt:279` | unchanged | Comment. |
| `runtime/translator/CMakeLists.txt:289` | unchanged | Shared build target or link input. |
| `runtime/translator/CMakeLists.txt:290` | unchanged | Shared build target or link input. |
| `runtime/translator/src/arm32rc/macho_link.h:500` | unchanged | Comment. |
| `runtime/translator/src/arm64_native.cpp:2442` | unchanged | Comment. |
| `runtime/translator/src/arm64_native.cpp:6529` | unchanged | Comment. |
| `runtime/translator/src/arm64_native.cpp:15113` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:589` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:600` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:3070` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:3075` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:35530` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:37343` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:49307` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:61023` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:61889` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim.cpp:68193` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_elfexec.cpp:15` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_elfexec.cpp:395` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_elfexec.cpp:624` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_forkwatch.cpp:39` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_forkwatch.cpp:72` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_forkwatch.cpp:115` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_forkwatch.cpp:123` | unchanged | Fixed sibling helper and argv after staging. |
| `runtime/translator/src/bionic_shim_forkwatch.cpp:131` | unchanged | Comment. |
| `runtime/translator/src/bionic_shim_forkwatch.cpp:145` | unchanged | Fixed sibling helper and argv after staging. |
| `runtime/translator/src/elfexec_main.cpp:1` | unchanged | Comment. |
| `runtime/translator/src/elfexec_main.cpp:59` | unchanged | Comment. |
| `runtime/translator/src/elfexec_main.cpp:64` | unchanged | Comment. |
| `runtime/translator/src/elfexec_main.cpp:92` | unchanged | Stable guest ELF sidecar directory. |
| `runtime/translator/src/forkwatch_watcher.h:4` | unchanged | Comment. |
| `runtime/translator/src/main.cpp:1283` | unchanged | Comment. |
| `runtime/translator/src/main.cpp:1382` | unchanged | Comment. |
| `runtime/translator/src/main.cpp:1395` | unchanged | Read exported symbols from the canonical file. |
| `runtime/translator/src/main.cpp:1413` | unchanged | Read exported symbols from the canonical file. |
| `runtime/translator/src/main.cpp:9331` | unchanged | Comment. |
| `runtime/translator/src/main.cpp:9461` | unchanged | Comment. |
| `runtime/translator/src/main.cpp:9484` | unchanged | Diagnostic or display text. |
| `runtime/translator/src/main.cpp:9727` | unchanged | Comment. |
| `scripts/build_dist.sh:256` | staged-canonical | Rewrite JRE paths on each runtime. |
| `scripts/build_dist.sh:257` | staged-canonical | Rewrite JRE paths on each runtime. |
| `scripts/build_dist.sh:258` | staged-canonical | Rewrite JRE paths on each runtime. |
| `scripts/build_dist.sh:259` | staged-canonical | Rewrite JRE paths on each runtime. |
| `scripts/build_dist.sh:260` | staged-canonical | Rewrite JRE paths on each runtime. |
| `scripts/build_dist.sh:261` | staged-canonical | Rewrite JRE paths on each runtime. |
| `scripts/build_dist.sh:356` | unchanged | Comment. |
| `scripts/build_dist.sh:374` | unchanged | Comment. |
| `scripts/build_dist.sh:381` | unchanged | Comment. |
| `scripts/build_dist.sh:393` | staged-canonical | Sign and verify both pairs. |
| `scripts/build_dist.sh:402` | staged-canonical | Sign and verify both pairs. |
| `scripts/build_dist.sh:415` | staged-canonical | Sign and verify both pairs. |
| `scripts/build_dist.sh:416` | staged-canonical | Sign and verify both pairs. |
| `scripts/build_dist.sh:417` | staged-canonical | Sign and verify both pairs. |
| `scripts/build_launcher.sh:37` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:326` | unchanged | Comment. |
| `scripts/build_launcher.sh:358` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:359` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:360` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:430` | unchanged | Comment. |
| `scripts/build_launcher.sh:478` | unchanged | Comment. |
| `scripts/build_launcher.sh:480` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:481` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:482` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:483` | staged-canonical | Bundle each variant, set its mode and report its size. |
| `scripts/build_launcher.sh:497` | unchanged | Comment. |
| `scripts/build_launcher.sh:514` | unchanged | Comment. |
| `scripts/gen_third_party_notices.sh:131` | unchanged | Documentation or attribution. |
| `scripts/gen_third_party_notices.sh:133` | unchanged | Documentation or attribution. |
| `scripts/gen_third_party_notices.sh:139` | unchanged | Documentation or attribution. |
| `scripts/rebuild_and_run.sh:122` | unchanged | Canonical process name for pkill. |
| `scripts/rebuild_and_run.sh:123` | unchanged | Comment. |
| `scripts/rebuild_and_run.sh:125` | unchanged | Comment. |
| `scripts/rebuild_and_run.sh:126` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:14` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:38` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:54` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:62` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:67` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:164` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:168` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:200` | unchanged | Comment. |
| `scripts/relink_bundle_deps.sh:202` | staged-canonical | Run the relink and signing block for both runtimes. |
| `scripts/relink_bundle_deps.sh:241` | unchanged | Diagnostic or display text. |
| `scripts/relink_bundle_deps.sh:253` | unchanged | Diagnostic or display text. |
| `scripts/relink_bundle_deps.sh:256` | unchanged | Diagnostic or display text. |
| `scripts/relink_bundle_deps.sh:258` | unchanged | Diagnostic or display text. |
| `scripts/relink_bundle_deps.sh:263` | unchanged | Diagnostic or display text. |
| `scripts/stage_framework_res.sh:7` | unchanged | Comment. |
| `scripts/stage_jre.sh:9` | unchanged | Comment. |
| `scripts/stage_shared_runtime.sh:20` | unchanged | Comment. |
