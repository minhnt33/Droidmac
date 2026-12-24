# Guest TLS after fork without exec (AC-40)

The [x18 spike](x18-spike-verdict.md) found that a forked child on macOS
15.8 loses x18 across system calls. This fixture checks the observable
effect on guest TLS when the child keeps running the same Android image.

## Build

I used Android NDK r30 (30.0.16248370), Clang 21.0.0, targeting
`aarch64-linux-android29` with dynamic bionic linkage. Homebrew downloaded
the `android-ndk` cask, but `hdiutil` stalled. I extracted the NDK from that
disk image into `~/Library/Android/sdk/ndk/30.0.16248370`.

From the repository root, pin the same NDK for a reproducible build.

```sh
export ANDROID_NDK_HOME="$HOME/Library/Android/sdk/ndk/30.0.16248370"
bash runtime/translator/test/guest_fork/build_fixture.sh
file runtime/translator/test/guest_fork/build/fork_tls
```

Without `ANDROID_NDK_HOME`, the script searches the SDK's NDK directories
and then the standard Homebrew locations. The output is an ARM aarch64
ELF executable for Android API 29 or later. API 29 gives the C11
`_Thread_local` counter native ELF TLS. The build uses `-O0` so the compiler
keeps the `pthread_self()` call inside the loop.

## Interpret a run

Run `fork_tls [N]` in the guest. The default is 10,000 iterations.
The parent sets the TLS counter to one and calls `fork()`. Without an
exec, the child clears `errno` before every `close(-1)`, increments the
inherited counter and compares its thread identity with the value it
observed just after the fork. The parent retries interrupted `waitpid()`
calls and returns the child's exit code.

| Status | Meaning |
| --- | --- |
| 0 | All iterations passed. |
| 2 | Expected at most one decimal count from 1 through 2147483647. |
| 3, 4 | Fork failed, or the parent could not collect a final status. |
| 10 | `close(-1)` failed to return −1 with `errno == EBADF`. |
| 11 | Counter lost its inherited value or failed to advance. |
| 12 | Child thread identity was zero or changed. |
| 128 + signal | A signal terminated the child. |

## Smoke verdict on macOS 15.8 (P2-FORK-SMOKE)

verdict: CRASH

Run with `bash runtime/translator/test/guest_fork/run_fork_smoke.sh` (exit 1).
The script lays the fixture out as the sidecar ELF of
`macapk-elfexec-legacy` (a direct ELF run: elfexec executes
`<dir>/.macapk-elfexec/<own name>`), with `MACAPK_ELFEXEC_SHIM_DIR` pointing
at the dist `bin/`.

- Host: macOS 15.8 (24H23), arm64.
- Binary: `build/dist/Droidmac.app/Contents/bin/macapk-elfexec-legacy`;
  `vtool -show-build`: platform MACOS, minos 15.0, sdk 12.0.
- Fixture: `fork_tls 10000` (NDK r30, API 29). The parent exited 11 on every
  run (N=100 once by hand, N=10000 twice), so the child did not complete the
  iterations. Exit 11 is the "TLS counter lost" check (`++counter != i + 2`),
  not a signal; the waitpid status was nonzero.
- The `[x18] guest fork child` line was present, so the fork diagnostic
  fires; the TLS assertion is what fails.

Transcript excerpt (stdout empty; `[null-recovery]` lines are the three the
run printed):

```
host: macOS 15.8 (24H23)
 platform MACOS; minos 15.0; sdk 12.0;
iterations: 10000
--- stderr ---
[svc-brk] SIGTRAP emulator installed (tag=0x4d41 insn=0xd429a820)
[x18] variant=canonical have_api=0 survives=0 pid=10468
[x18] FATAL: x18 preservation is NOT ACTIVE (variant=canonical). Expected macOS 26.4+ TPIDR_EL0 bit 48 with the com.apple.security.custom-x18-abi-toggle entitlement.
[x18]   Refusing to load arm64 guest code. Override at your own risk with MACAPK_ALLOW_UNSAFE_X18=1.
[x18] guest fork child: x18 unprotected (legacy variant) pid=10470
[null-recovery] PC=0x104c549e0 fault=0x1042 insn=0xb9000128 STR Rt=8 (x18-trap: zeroing X dest, advancing PC)
[null-recovery] PC=0x104c54a8c fault=0x1043 insn=0xb9400128 LDR Rt=8 (x18-trap: zeroing X dest, advancing PC)
[null-recovery] PC=0x104c54a94 fault=0x1043 insn=0xb9000128 STR Rt=8 (x18-trap: zeroing X dest, advancing PC)
--- end (rc=11) ---
CRASH: fixture exit 11
```

The `variant=canonical` / FATAL lines come from pid 10468, which is not the
guest: it is the forkwatch watcher the shim spawns from the canonical-stamped
`bin/macapk-elfexec`. The `[null-recovery]` lines show guest TLS accesses
through x18 faulting at a near-null address and being zeroed by the shim's
x18 trap. The first STR is the pre-fork `counter = 1` store in the parent; the
following LDR/STR are the child's counter access. The child reads back 0, so
a guest that forks without exec on 15.8 does not keep working TLS in the
child. This routes P2-FORK-FALLBACK.
