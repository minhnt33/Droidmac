# Guest TLS after fork without exec (AC-40)

The [x18 spike](x18-spike-verdict.md) found that a forked child on macOS
15.8 loses x18 across system calls. This fixture checks the observable
effect on guest TLS when the child keeps running the same Android image.

## Build

The fixture is built with Android NDK r30 (30.0.16248370), Clang 21.0.0,
targeting `aarch64-linux-android29` with dynamic bionic linkage. If mounting
the Homebrew `android-ndk` cask with `hdiutil` stalls, extract the NDK from
its disk image into `~/Library/Android/sdk/ndk/30.0.16248370`.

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

## Fallback (verdict CRASH) (P2-FORK-FALLBACK)

The smoke verdict above is CRASH (child exit 11, TLS counter lost), so guest fork is refused on the legacy variant. The legacy predicate is `macapk_x18_legacy_variant()` (`x18_fork.h`), the same one P2-FORK-DIAG and P2-TRIPWIRE use. The modern variant is unchanged.

What changed:

- `__macapk_arm64_fork` (`bionic_shim_forkwatch.cpp`): on legacy it logs `[x18] guest fork refused on legacy variant (fork child would lose x18) pid=<p>`, sets errno to 11 and returns -1 before any process exists. 11 is Bionic's EAGAIN: the guest reads the host errno with Bionic numbering, where Darwin's 35 would read as EDEADLK (the first run returned 35 and the fixture reported it as such). The log helper is `macapk_x18_log_fork_refused(suffix)`; it only uses `write(2)` and preserves errno.
- `clone_fork_on` in `__macapk_arm64_syscall_impl` (`bionic_shim.cpp`): the `MACAPK_CLONE_FORK` default is now off on legacy, so `clone(SIGCHLD)` answers `-ENOSYS` with the existing UNIMPLEMENTED line. An explicit value still wins: `MACAPK_CLONE_FORK=1` forks on legacy as before (the child keeps the P2-FORK-DIAG mark and, per the smoke, still crashes), `=0` is off everywhere.
- The `flags == 0 && macapk_ptrace_emu_on() && !g_ptrace_emu.is_child` branch (same function): on legacy it logs the same line with ` path=ptrace-emu` appended and returns -1/EAGAIN (`macapk_router_eagain()`) before `::socketpair`/`::fork`. `macapk_ptrace_emu_on()` needs `MACAPK_PTRACE_EMU` and the pairip surface (`MACAPK_PAIRIP_APP`); without them the branch is not reached and the old `-ENOSYS` applies.

Fixture and smoke: `fork_tls` gained `clone0` (raw `clone(0)`, reaches the ptrace-emu branch) and `clone17` (`clone(SIGCHLD)`) modes and exits 5 when the fork fails with EAGAIN. `run_fork_smoke.sh` gained `FORK_EXPECT=refuse`, `FORK_MODE`, `FORK_VARIANT=legacy|modern`, `FORK_REFUSE_PATH` and `MACAPK_SHIM_DIR`. `x18_fork_fallback_test.sh` covers the cases below; `x18_fork_test.sh` and `x18_fork_diag_cases_test.sh` now expect the refusal on legacy.

Running the smoke against a freshly built shim: the build-dir shim is linker-signed and its ANGLE `@rpath` references need `libEGL`/`libGLESv2`, so copy the shim, the bundle `lib*.dylib` and the `Resources` ANGLE libs into one dir, re-sign the shim ad hoc, and pass it as `MACAPK_SHIM_DIR`. `MACAPK_FORK_WATCHER=0` silences the watcher, which otherwise starts from the canonical `bin/macapk-elfexec`.

Transcripts (macOS 15.8, `macapk-elfexec-legacy` sdk 12.0):

```
legacy, fork():
  fork() = -1 errno=11 (EAGAIN)
  [x18] guest fork refused on legacy variant (fork child would lose x18) pid=2060                      rc=5
legacy, MACAPK_PTRACE_EMU=1 MACAPK_PAIRIP_APP=1, clone(0):
  clone(0) = -1 errno=11 (EAGAIN)
  [x18] guest fork refused on legacy variant (fork child would lose x18) pid=63934 path=ptrace-emu     rc=5
legacy, clone(SIGCHLD), default:
  clone(SIGCHLD) = -1 errno=38
  [arm64-shim] clone(flags=0x11 ...) UNIMPLEMENTED -> -ENOSYS (MACAPK_CLONE_FORK=0)
legacy, clone(SIGCHLD), MACAPK_CLONE_FORK=1 (explicit env wins):
  [arm64-shim] clone(flags=0x11) -> fork() -> child pid 67532      fixture exit 11 (child still crashes)
```

No signal in any refused run, and no `CHILD-RAN-GUEST-CODE` or `guest fork child` line.

Modern variant (`macapk-elfexec`, same shim, `MACAPK_ALLOW_UNSAFE_X18=1` so the gate lets guest code run on this 15.8 host):

```
modern fork()                              forks; child exit 11 (15.8 has no x18 preservation), no refusal line
modern fork() + MACAPK_PTRACE_EMU=1        same (fork() never takes the ptrace-emu branch)
modern clone(0) + PTRACE_EMU + PAIRIP_APP  ptrace-emu branch forks; CHILD-RAN-GUEST-CODE; rc 0
modern clone(SIGCHLD)                      [arm64-shim] clone(flags=0x11) -> fork() -> child pid ...; child exit 11
```

The exit-11 results on modern are the host's missing x18 support, the same crash as legacy, so they say nothing about the change. Modern is unchanged by inspection: every new branch is guarded by `macapk_x18_legacy_variant()`, which is false for sdk >= 13 and for an unknown stamp, and the `MACAPK_CLONE_FORK` default stays on for it. `x18_fork_test.sh` and `x18_fork_fallback_test.sh` assert that `__macapk_arm64_fork` on a modern stamp still forks silently.
