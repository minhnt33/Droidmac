# macOS 26 (modern runtime variant)

## Purpose

The modern runtime variant (`macapk-runtime` and `macapk-elfexec`) is built
against the macOS 26 SDK. macOS 26 is verified by **build only**: the
Mach-O build stamps are asserted on the dist bundle, and the variant selector
is tested on the host. There is **no runtime test on macOS 26** (no macOS 26
machine was available; the hosts used are macOS 15.x).

The `-legacy` pair keeps SDK 12 so the x18 register is preserved
(see `docs/x18-spike-verdict.md`, `docs/broker-x18.md`).

## Build stamps (`vtool -show-build`)

Checked on `build/dist/Droidmac.app` (output of `scripts/build_dist.sh`; the
installed `/Applications/Droidmac.app` has a byte-identical `macapk-elfexec`).
The expected majors are enforced by `scripts/audit_bundle_deps.sh:133-137`
(26 for the canonical pair, 12 for `-legacy`).

Canonical (modern), `sdk 26.1`:

```
build/dist/Droidmac.app/Contents/Resources/macapk-runtime:
Load command 11
      cmd LC_BUILD_VERSION
  cmdsize 32
 platform MACOS
    minos 15.0
      sdk 26.1
   ntools 1
     tool LD
  version 1230.1
```

```
build/dist/Droidmac.app/Contents/bin/macapk-elfexec:
Load command 11
      cmd LC_BUILD_VERSION
  cmdsize 32
 platform MACOS
    minos 15.0
      sdk 26.1
   ntools 1
     tool LD
  version 1230.1
```

Legacy (contrast), `sdk 12.0`:

```
build/dist/Droidmac.app/Contents/Resources/macapk-runtime-legacy:
Load command 59
      cmd LC_BUILD_VERSION
  cmdsize 24
 platform MACOS
    minos 15.0
      sdk 12.0
   ntools 0
```

```
build/dist/Droidmac.app/Contents/bin/macapk-elfexec-legacy:
Load command 18
      cmd LC_BUILD_VERSION
  cmdsize 24
 platform MACOS
    minos 15.0
      sdk 12.0
   ntools 0
```

## Selector test

`DROIDMAC_FORCE_RUNTIME=modern` resolves to `modern` in
`debug/variant_override_test.sh:50-70` (it exports the variable, then drives
`RuntimeInstall.selectedVariant()` through `set-variant modern` and asserts
`check_state modern`). Per `debug/variant_override_cases_test.sh:62-63` the
variable is not honoured per process: the persisted `runtime-variant` file
wins, so the test pins the file as well. Result:

```
PASS: shared variant selection, staleness, argument and write errors
```

The selector matrix (including the forced `modern` row) also passes:

```
PASS: 40/40 runtime variant selections
PASS: variant selector no-cache / override-refresh / version-compare cases
```

## SDK requirement for native `scandirat`

The build host SDK is `xcrun --show-sdk-version` = **26.1**. `scandirat` is
only declared by the macOS SDK from **26.4**, so on SDK 26.1 the native call is
compiled out. `runtime/translator/src/bionic_shim.cpp:47885-47890` gates it on
`__MAC_OS_X_VERSION_MAX_ALLOWED >= 260400` plus
`__builtin_available(macOS 26.4, *)`; otherwise
`macapk_darwin_scandirat_fallback` (called at `bionic_shim.cpp:47891`, header
included at `bionic_shim.cpp:94`, contract test
`runtime/translator/test/scandirat_fallback_contract_test.c`) is used.

- **Release builds of the modern variant need SDK >= 26.4** to get native
  `scandirat`.
- Builds on older SDKs (such as 26.1 here) still work: the fallback covers
  them, with the same behaviour.
- Other SDK-gated paths (for example the AVAudio error API) are likewise
  compiled out on 26.1.

## Reproduce

```sh
cd /Users/minhnt/Projects/Droidmac
B=build/dist/Droidmac.app/Contents
vtool -show-build $B/Resources/macapk-runtime
vtool -show-build $B/bin/macapk-elfexec
vtool -show-build $B/Resources/macapk-runtime-legacy
vtool -show-build $B/bin/macapk-elfexec-legacy
bash debug/variant_override_test.sh
bash debug/variant_selector_test.sh
bash debug/variant_selector_cases_test.sh
xcrun --show-sdk-version
rg -n scandirat runtime/translator/src/bionic_shim.cpp
```
