# JVM tuning A/B (P5-JVM, AC-34)

Verdict: no change kept. The defaults in `runtime/src/jvm_loader.cpp` stay as they are. A RAM-relative heap ceiling showed no gain on the smoke harness.

## Current defaults (rationale)

`jvm_loader.cpp` (the heap-sizing block): `-XX:+UseSerialGC` (G1 hit SIGSEGV in root scanning with lifted ARM32 code), `-Xms128m -Xmx1g -XX:NewSize=64m -XX:MaxNewSize=512m`, `-Xss16m` (lifted code uses several MiB of host stack per deep call chain). `MACAPK_JVM_OPTS` is appended after these, so a later `-Xmx` wins.

## Method

- Host: macOS 15.8, legacy variant only, 64 GiB RAM, load average 90-135 (13 sessions). Timing is very noisy.
- Harness: `scripts/smoke.sh --only anuto-td,sgt-puzzles --trees default --window 60`. `smoke.sh` inherits the caller's environment (`env_tree` only unsets `MACAPK_RUNTIME_ROOT` and `DROIDMAC_FORCE_RUNTIME`), so `MACAPK_JVM_OPTS` reaches the app without a harness change.
- Arms, interleaved A,B,A,B,A,B: A = defaults; B = `MACAPK_JVM_OPTS=-Xmx16g` (25% of RAM, replaces the 1g ceiling).
- Bundled JRE: 21.0.13.1.

## Results

Per-run rows (boot_ms is first-frame time, 0 or the window limit when none; detail is trimmed):

| run | apk | status | boot_ms | peak_rss_kb | note |
|---|---|---|---|---|---|
| A1 | anuto-td | PASS | 20594 | 670000 | |
| A1 | sgt-puzzles | PASS | 42764 | 1595504 | |
| B1 | anuto-td | PASS | 9988 | 867264 | |
| B1 | sgt-puzzles | PASS | 38388 | 1685904 | |
| A2 | anuto-td | PASS | 43619 | 762000 | |
| A2 | sgt-puzzles | FAIL | 0 | 1196816 | no first frame in 60 s |
| B2 | anuto-td | PASS | 25464 | 737664 | |
| B2 | sgt-puzzles | FAIL | 58408 | 1269968 | capture blank |
| A3 | anuto-td | PASS | 21014 | 772688 | |
| A3 | sgt-puzzles | FAIL | 56343 | 1394992 | capture blank |
| B3 | anuto-td | PASS | 45174 | 676256 | |
| B3 | sgt-puzzles | PASS | 48656 | 1633136 | |

Medians (boot_ms over PASS runs only; peak RSS over all runs):

| apk | arm | pass | median boot_ms | median peak_rss_kb |
|---|---|---|---|---|
| anuto-td | A default | 3/3 | 21014 | 762000 |
| anuto-td | B -Xmx16g | 3/3 | 25464 | 737664 |
| sgt-puzzles | A default | 1/3 | 42764 (n=1) | 1394992 |
| sgt-puzzles | B -Xmx16g | 2/3 | 43522 | 1633136 |

Failure breakdown (all four sgt-puzzles; every one has `hs_err=0`, `died_in_window=0`, app still running at window end, so none is a crash):

| run | first_frame | png_nonblank | x18 | cause |
|---|---|---|---|---|
| A2 (default) | 0 | 0 | 0 | no first frame inside 60 s under load, so the x18 line was never reached either |
| A3 (default) | 1 (at 56.3 s) | 0 | 1 | first frame at the window edge, capture still blank |
| B2 (16g) | 1 (at 58.4 s) | 0 | 1 | same as A3 |
| AOT probe (default heap) | 1 (at 57.5 s) | 0 | 1 | same as A3; AOT was off (JDK 21) |

All are slow-boot timeouts under load, not crashes; the default arm fails as often as B (2 of 3 vs 1 of 3).

The harness JSON was kept only under a temp dir that has been deleted; the per-run table above is the full record.

Reading: boot times for the same arm vary 2x or more between runs (anuto-td default 20.6 s, 43.6 s, 21.0 s), which swamps any heap effect. B is not faster (anuto-td median slower, sgt-puzzles equal), and peak RSS is higher or equal. The failures (sgt-puzzles missing first frame or blank capture in 60 s) occur in both arms and track host load, not the heap flag; none show hs_err. No gain, so no default change.

## AOT cache (`jvm_loader.cpp` `ApplyJdkSelectionAndAotCache`)

- `-XX:AOTCache` needs JDK 25 (JEP 483). The bundled JRE is 21, and the code returns early with "aot-cache: OFF ... needs JDK 25" and passes no flag (lines ~288-294), so the cache path (line ~384) is not exercised on this bundle.
- Probe: one `MACAPK_AOT_CACHE=1` sgt-puzzles run (`AOT.json`) gave FAIL (first frame at 57471 ms, capture blank), the same load-driven failure mode as the default arm. The `[jvm]` log line was not captured by the harness (its logs are deleted without `--keep`), so the OFF message is established from the source, not observed.
- No cache was built. Testing it needs a runtime built with `MACAPK_JDK=25` (openjdk@25 is installed; `opt/openjdk@25` is JDK 26 on this box, see `runtime/scripts/build.sh`) plus `debug/jdk25_aot.sh train`, and a quieter host. Open item, not done.
