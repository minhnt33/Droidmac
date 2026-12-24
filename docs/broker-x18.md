# Broker and service-host x18 trace (AC-17)

**Verdict: STAMP** the legacy `macapk-runtime`. This executable runs service
hosts for the broker, including Google Play services (GMS). The broker
`macapk-system` has no in-process path to `macapk_arm64_load_prelude()` and
needs no separate x18 stamp. On macOS 15.8 the main executable's SDK at
exec determined x18 preservation, including through a symlink
(`docs/x18-spike-verdict.md:21-23`, `docs/x18-spike-verdict.md:32-34`).

## Broker process

1. The LaunchAgent runs `Contents/Helpers/macapk-system`, built from
   `SystemBrokerMain.c` (`scripts/build_launcher.sh:239-251`). Its `main` loads
   the bundled JVM, supplies the framework and loader jars and the Binder
   library path, then invokes `SystemServer.main` via JNI
   (`launcher/SystemBrokerMain.c:51-64`, `launcher/SystemBrokerMain.c:84-96`).
2. `SystemServer.main` publishes the Binder endpoint and calls
   `bootSystemServices()` (`runtime/java/com/macapk/loader/SystemServer.java:1222-1237`).
   The native transport loads `libmacapk-binder.dylib`
   (`runtime/java/android/os/MacApkBinderTransport.java:81-107`). Its target
   contains only `binder_mach.cpp` and links `bsm` (`runtime/CMakeLists.txt:506-508`).
   The guest loader lives in a separate library, `macapk-bionic-shim`
   (`runtime/translator/CMakeLists.txt:81-87`).

## From a service request to the host

- At boot, eligible system packages get jobs that call `ensureRunning`
  (`runtime/java/com/macapk/loader/SystemServer.java:873-881`,
  `runtime/java/com/macapk/loader/SystemServer.java:896-905`). The default
  system package list includes GMS
  (`runtime/java/com/macapk/loader/MacApkPackageManager.java:6208-6213`).
- On demand, `TX_START` calls `start` → `ensureServiceProcess` → `ensureRunning`
  (`runtime/java/com/macapk/loader/SystemServer.java:562-566`,
  `runtime/java/com/macapk/loader/SystemServer.java:979-985`,
  `runtime/java/com/macapk/loader/SystemServer.java:446-449`).
  A live app process is reused. A cold start calls `launch` and waits for
  attachment with a timeout (`runtime/java/com/macapk/loader/SystemServer.java:276-300`).
- `launch` resolves the installed app's `CFBundleExecutable`. A missing or
  non-executable stub fails the launch. A nonempty `MACAPK_BROKER_RUNTIME`
  instead runs the supplied binary with `--apk` for development
  (`runtime/java/com/macapk/loader/SystemServer.java:335-366`). Both paths set
  `MACAPK_SERVICE_HOST=1` and `MACAPK_BROKER=1` in the child's environment.
  `ProcessBuilder.start()` creates a separate PID. Early exit fails the pending
  attachment (`runtime/java/com/macapk/loader/SystemServer.java:375-377`,
  `runtime/java/com/macapk/loader/SystemServer.java:399-408`).
- The installed executable is a renamed copy of `MacApkAppStub`
  (`scripts/build_launcher.sh:155-156`, `launcher/BundleGenerator.swift:904-906`,
  `launcher/BundleGenerator.swift:961-964`). It calls `RuntimeInstall.ensureStaged`
  to resolve `Resources/macapk-runtime` (`launcher/AppStubMain.swift:802-806`,
  `launcher/InstallCore.swift:6356-6361`, `launcher/InstallCore.swift:5592-5600`).
  The stub replaces itself via `execv`, using a symlink for the primary
  process when available and the runtime path directly for secondary processes
  (`launcher/AppStubMain.swift:1287-1317`, `launcher/AppStubMain.swift:1330-1342`).

## Guest code in the runtime process

1. `macapk-runtime` loads the Bionic shim when available and calls `Boot.run`
   (`runtime/src/main.cpp:3701-3711`, `runtime/src/main.cpp:3912-3939`).
   `Boot.run` creates the app class loader and calls `SystemClient.attach`
   before `Application.onCreate`. A service host runs the main loop without
   launching an activity (`runtime/java/com/macapk/loader/Boot.java:1504-1510`,
   `runtime/java/com/macapk/loader/Boot.java:2660-2663`,
   `runtime/java/com/macapk/loader/Boot.java:2925-2932`).
2. The broker sends `TX_SCHEDULE_START` to the app's registered Binder.
   The app posts `ServiceRegistry.start` to its own main looper
   (`runtime/java/com/macapk/loader/SystemServer.java:985-993`,
   `runtime/java/com/macapk/loader/SystemClient.java:174-185`,
   `runtime/java/com/macapk/loader/SystemClient.java:223-231`).
3. If the app requests an arm64 library, `AppClassLoader.findLibrary` can
   return a cached or newly translated wrapper
   (`runtime/java/com/macapk/loader/AppClassLoader.java:1422-1429`,
   `runtime/java/com/macapk/loader/AppClassLoader.java:1441-1459`).
   Its constructor calls the shim through the first GOT slot
   (`runtime/translator/src/arm64_macho_emit.cpp:536-539`,
   `runtime/translator/src/arm64_macho_emit.cpp:815-825`).
4. The wrapper calls `__macapk_arm64_native_load` for an embedded blob or
   `__macapk_arm64_native_load_from_path` for a file
   (`runtime/translator/src/arm64_native.cpp:15032-15035`,
   `runtime/translator/src/arm64_native.cpp:15060-15063`). The only other
   caller of `macapk_arm64_load_prelude()` is `__macapk_arm64_native_load_abs`
   (`runtime/translator/src/arm64_native.cpp:15136-15139`).

## Applied (P2-BROKER-APPLY)

No source change was needed: every service-host path already goes through
the variant mapping, so the STAMP verdict is satisfied by the legacy
`macapk-runtime` build alone. Verified unchanged:

- `SystemServer.launch` names no runtime path. It runs the installed app's
  stub, or the `MACAPK_BROKER_RUNTIME` development override
  (`runtime/java/com/macapk/loader/SystemServer.java:349-365`).
- The stub resolves its runtime only through `RuntimeInstall.ensureStaged`
  (`launcher/AppStubMain.swift:802`). `install()` stages the variant selected by
  `RuntimeInstall.selectedVariant` (`launcher/InstallCore.swift:5582-5608`) under
  the canonical staged name, copying `macapk-runtime-legacy` over
  `Resources/macapk-runtime` (`launcher/InstallCore.swift:5537-5544`). The
  staged path does not end in `-legacy`; its bytes do.
- The launcher's `--gms` flow takes the runtime from `RuntimeInstall.resolveRuntime`
  (`launcher/MacApkLauncherApp.swift:1721-1724`, callers at `:2672`, `:6486`,
  `:6992`), the same staged file. `BundleGenerator` links to `stagedRoot`
  (`launcher/BundleGenerator.swift:401`).
- Service hosts enter the same `main` as apps, so the eager probe
  (`runtime/src/main.cpp:3723-3729`) runs in every host that finds the Bionic
  shim. `runtime/scripts/build.sh` already ships the `-legacy` runtime
  (`runtime/scripts/build.sh:481`, `:690-691`) and builds no separate broker
  binary, so it is unchanged.

Regression test: `debug/broker_apply_test.sh`.

Host gate: on a legacy host, launch with `--gms`, then
`grep '\[x18\] variant=' ~/Library/Logs/macapk/*`. Expect one eager line per
service-host pid.

All three loaders return null if the prelude refuses the load. By default,
a failed x18 capability check stops the load before guest constructors run.
Setting `MACAPK_ALLOW_UNSAFE_X18` bypasses that refusal
(`runtime/translator/src/arm64_native.cpp:14406-14411`,
`runtime/translator/src/arm64_native.cpp:14427-14437`).
