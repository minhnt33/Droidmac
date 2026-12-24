# x18 spike on macOS 15.8 (M1 Max, hw.ncpu=10) - VERDICT

Raw output: `x18-spike-15.8.txt` (build commands, vtool -show-build, codesign -d, every run, soak, AMFI log).
Matrix is survived/total checks, summed over 8 rounds of the full short suite per binary (`python3 -I agg.py x18-spike-15.8.txt`).

| case | ctl26 (sdk 26.1) | ctl26_nox18 | plat15 (min15/sdk12, link flag) | rs12 (min12/sdk12) | rs15 (min15/sdk12) | rs12_nox18 | rs12_plain (no runtime, no ents) |
|---|---|---|---|---|---|---|---|
| a_main_thread | 94/1280 FAIL | 112/1280 FAIL | 1280/1280 | 1280/1280 | 1280/1280 | 1280/1280 | 1280/1280 |
| b_threads20 | 1708/25600 FAIL | 2050/25600 FAIL | 25600/25600 | 25600/25600 | 25600/25600 | 25600/25600 | 25600/25600 |
| c1_sigusr1_raise | 0/1600 FAIL | 0/1600 FAIL | 1600/1600 | 1600/1600 | 1600/1600 | 1600/1600 | 1600/1600 |
| c2_timer_signal_spin | FAIL (3431796420/3431822000) | FAIL (3093815264/3093834000) | all | all | all | all | all |
| d_fork_child (no exec) | 91/1280 FAIL | 124/1280 FAIL | 121/1280 FAIL | 134/1280 FAIL | 129/1280 FAIL | 115/1280 FAIL | 118/1280 FAIL |
| d2_fork_child_new_thread | 93/1280 FAIL | 128/1280 FAIL | 123/1280 FAIL | 130/1280 FAIL | 120/1280 FAIL | 117/1280 FAIL | 123/1280 FAIL |
| d3_fork_then_exec_symlink | 100/1280 FAIL | 115/1280 FAIL | 1280/1280 | 1280/1280 | 1280/1280 | 1280/1280 | 1280/1280 |
| e_exec_via_symlink | 81/1280 FAIL | 132/1280 FAIL | 1280/1280 | 1280/1280 | 1280/1280 | 1280/1280 | 1280/1280 |
| f_soak60s_20threads | not run | not run | 4558446976/4558446976 | 4869446608/4869446608 | 5492022064/5492022064 | not run | not run |

(c2 full counts for passing variants are equal survived==total, see raw file; agg.py prints them.)

## Facts
- Real stamps that landed (vtool): `-Wl,-platform_version,macos,15.0,12.0` DID land as minos 15.0 / sdk 12.0 (clang driver did not override). Restamp `12.0 12.0` -> minos 12.0/sdk 12.0; restamp `15.0 12.0` -> minos 15.0/sdk 12.0. Default link: minos 15.0 / sdk 26.1.
- `have_api=0` (os_set_custom_x18_abi_enabled absent) on every run, as expected.
- dlopen of the sdk-26.1 libstub.dylib succeeded in every run (stub_fn(41)=42); only the main executable's sdk decided survival.
- TPIDR bit 48: reads 0 right after the OR-in on 15.8 (bit48_start=0 on every run), so the msr is a no-op here; survival comes purely from the sdk<13 stamp. Do not rely on bit48 as the capability signal on 15.x.
- Unrelated to the stamp the control (sdk 26.1) loses x18 in ~92% of checks (a_main_thread 94/1280).

## AMFI
- No kill. All 56 short-run executions exited 0 (EXIT=0 x56), including hardened-runtime ad-hoc binaries carrying `com.apple.security.custom-x18-abi-toggle` (key confirmed at jit-entitlements.plist:46). `log show --last 30m` for amfid/AppleMobileFileIntegrity returned only the header line (no events).
- One plist suffices: rs12 (with the key) and rs12_nox18 (without) behave identically, and the ctl26 pair behave identically. The key has no effect on 15.8; the stamp alone decides.
- Hardened runtime is not a factor: rs12_plain (no runtime, no entitlements) equals rs12.

## Which stamp passes
- plat15, rs12, rs15 all pass: main, 20 threads, SIGUSR1 raise, 1 s timer-signal spin (SIGALRM every 500 us), exec through symlink, fork+exec through symlink, 60 s soak with 20 threads (2 x ncpu). Zero losses.
- Every stamp, including the sdk-12 ones, FAILS bare fork() without exec: the child (main thread and any thread it creates) is back to ~10% survival, same as the unstamped control. The stamp is applied at exec; a forked child does not keep it on 15.8.

## Caveat that matters for go/no-go
Upstream runtime does bare `::fork()` for guest clone(): `bionic_shim.cpp:49983` (clone -> fork, child continues guest code), `bionic_shim_forkwatch.cpp:214/219/268`, `elfexec_main.cpp:454`. Guest code running in such a child will lose x18 on 15.8 with every tested stamp (d_fork_child, d2). fork+exec is fine.

## Verdict
GO for the stamp mechanism for the main process, its threads, signals and exec (any of plat15 / rs12 / rs15; plat15 is simplest, a link flag with no vtool step, minos 15.0 is fine). 
NO-GO for any guest path that continues running guest arm64 code in a bare fork() child: that needs a different answer (re-exec the child via the stamped binary, or avoid fork-without-exec) before a macOS 15 port can claim x18 correctness there.
Overall: GO WITH CONDITION - scope the port so that bare-fork guest children are re-exec'd or refused.

Not covered: JIT regions (MAP_JIT) interplay, macOS 15.x other than 15.8, x86_64 translated callers, the real runtime binary (probe only).

---

# FOLLOW-UP (fork children) - raw output in x18-spike-15.8.txt, sections "FOLLOW-UP"
Binaries: p2_ctl26 (minos 15.0 / sdk 26.1) and p2_rs12 (minos 12.0 / sdk 12.0), both hardened ad-hoc with ent-full.plist. 8 rounds each (`python3 -I agg.py x18-spike-15.8.txt "##### FOLLOW-UP"`).

## Child-type matrix (survived/total, 8 rounds)
| child type / probe | ctl26 | rs12 |
|---|---|---|
| k0a raw SYS_fork, x18 at the first instruction after svc returns in child (parent had set sentinel) | 0/800 | 0/800 |
| k0b ... after 1 more syscall | 0/800 | 0/800 |
| k0c ... after 1000 more syscalls | 0/800 | 0/800 |
| k1a libc fork(), first read after fork() returns in child | 0/800 | 0/800 |
| k1b ... after 1 syscall | 0/800 | 0/800 |
| k6a pthread_atfork child handler sees parent's x18 | 0/800 | 0/800 |
| k6b x18 after the atfork handler returns | 0/800 | 0/800 |
| k5a child re-sets x18, reads at once (no syscall) | 400/400 | 400/400 |
| k5b re-set, then 1 syscall | 0/400 | 0/400 |
| k5c re-set, then 10 syscalls | 0/400 | 0/400 |
| k5d re-set, then 100 syscalls | 0/400 | 0/400 |
| k5e re-set, then 1000 syscalls | 0/400 | 0/400 |
| k5f re-set, 5 ms pure spin (async preemption only) | 28/160 | 35/160 |
| k2a vfork() child running C code (set x18, getppid/sched_yield, check) | 0/1280 | 0/1280 |
| k2b vfork parent's x18 after the child exits | 0/64 | 64/64 |
| k2c vfork then execv self (stamped image) | 2345/10240 | 10240/10240 |
| k3 posix_spawn of the binary | 2312/10240 | 10240/10240 |
| k4 fork then immediate execv self, exec'd image checks | 14811/64000 | 64000/64000 |
| k4a/k4b pre-exec window in the fork child: first read / after 1 syscall | 0/400, 0/400 | 0/400, 0/400 |

Window fork-return to just-before-execv (k4, 8 rounds x 50 forks, per-round min/avg/max): min 1083-1333 ns, avg 1443-1789 ns, max 1875-3041 ns (the 16 INFO k4 lines, ctl26 then rs12, are in the raw file). Every one of those children had no x18 even at the first instruction (k0a, k4a).

Reading: the fork child is unprotected from its very first instruction and stays so for good (re-setting x18 buys only syscall-free instructions; k5b-e all 0). It is the same for libc fork, raw fork, the atfork handler, a vfork child, and a new thread created in a fork child (d2 in the earlier matrix). Anything that goes through exec (execv, posix_spawn, vfork+exec, fork+exec) gets the protection back in the new image. The vfork PARENT is unharmed (64/64 on rs12).

## Mechanism (partly verified, partly inferred)
- Verified from the SDK header (Kernel.framework machine_machdep.h:40-43): preservation is a PER-THREAD machine flag, `ARM_MACHINE_THREAD_PRESERVE_X18` in machine_thread.flags ("Thread is entitled to use x18, don't smash it when switching to thread"), compiled only when !__ARM_KERNEL_PROTECT__.
- Verified by measurement: sdk<13 stamp gives the flag to the exec'd main thread and to pthreads created later in that process (b_threads20 20/20 ok), but NOT to the main thread of a fork child nor to threads created inside the fork child. exec restores it. So the flag is derived from something at exec that fork does not carry over.
- Inferred, NOT verified: a task/proc-level attribute (the LC_BUILD_VERSION sdk) is read at exec and consulted at thread creation, and the fork path does not copy it. No open-source XNU tree exists locally (mdfind/~/Projects/ /tmp checked) and the network is out of bounds, so the xnu code path was not read.
- Kernel binary strings (/System/Library/Kernels/kernel.release.t6000): the only x18 entitlement string is `com.apple.private.custom-x18-abi` (private). A hardened ad-hoc binary signed with exactly that key is SIGKILLed (EXIT=137, SIP enabled; both with and without hardened runtime). The `com.apple.security.custom-x18-abi-toggle` key upstream uses does not appear in the 15.8 kernel strings and had no effect (earlier matrix). The AMFI log gave no readable reason line, so the cause of the kill is inferred.
- Userland restore on 15.8: none found. SDK headers have no x18 / posix_spawnattr x18 attribute (posix_spawnattr_set*_np list checked: auditsessionport, binpref, archpref, exceptionports, specialport, nosmt, csm); `dyld_info -exports` of libsystem_kernel/c/platform/pthread/dyld has no x18-related symbol; the dyld shared cache has no "custom-x18" / "x18_abi" string; os_set_custom_x18_abi_enabled absent. (nm on /usr/lib/system/*.dylib alone is not conclusive on 15.x; dyld_info and the cache grep were used.) TPIDR_EL0 bit 48 reads back 0 after msr on 15.8.

## Upstream impact (read-only, /tmp/macapk-research/src/runtime)
| site | what runs in the child | trigger | x18 on legacy-stamp |
|---|---|---|---|
| translator/src/bionic_shim.cpp:49983 (`case 220` SYS_clone, fork shape: a2==0, flags subset, SIGCHLD; :49956-49963) child returns 0 at :49997 | GUEST arm64 code resumes in the child after the clone svc; no exec guaranteed | guest raw clone(SIGCHLD) / guest libc fork; per forkwatch.cpp:22-25, Instagram ForkJail::forkAndRun runs a function in the child | LOST from first instruction; no re-enable in the branch (:49984-49997) |
| bionic_shim.cpp:50037 (in-layer ptrace emu, clone flags==0, MACAPK_PTRACE_EMU=1, default off, :50032) child returns 0 at :50048 | guest child code (pairip supervisor) | opt-in | LOST; opt-in only |
| bionic_shim_forkwatch.cpp:268 `__macapk_arm64_fork` (guest by-name fork import) | guest code after fork (returns r to guest) | guest calling libc fork() | LOST |
| bionic_shim_forkwatch.cpp:214 and :219 (double-fork fallback of the watcher, only if the elfexec helper is missing/stale) | host-only `watcher_main`, no guest code | first fork of an app | not affected (no x18 use) |
| elfexec_main.cpp:454 (`--macapk-forkwatch` helper) | host-only `watcher_main` | spawned by posix_spawn at forkwatch.cpp:164 | not affected |
| forkwatch.cpp:164, cocoa_bridge.mm:3899, apk_unpacker.cpp:128/2698, location_bridge.mm:276, user_verification_bridge.mm:248, main.cpp:111 (posix_spawn) | fresh image | host helpers | not affected; but any helper that runs GUEST code (macapk-elfexec) must itself carry the stamp (it is signed at build.sh:553) |
| clone with CLONE_VM / CLONE_VFORK (guest vfork/posix_spawn style) | n/a | flags fail the `(flags & ~kHonourable)==0` test at :49959-49962 | falls through to -ENOSYS; no guest vfork path exists |
| src/app_process_group.cpp | no fork/vfork (only kills descendants; :37, :40 mention un-exec'd forks) | quit paths | not affected |
| Java Runtime.exec (StatusBarDriver.java:1345) | JDK posix_spawn path, no guest code | host UI | not affected |
| main.cpp:2196-2204 comment: "a guest's fork+execve helpers (yt-dlp, ffmpeg through macapk-elfexec)" | guest code between fork and execve, then a stamped elfexec image | guest fork+execve | window unprotected (~1.1-3 us in the minimal probe, longer for real code), new image protected (k4) |

How upstream handles x18 in fork children on 26.4: it never calls os_set_custom_x18_abi_enabled at all (dlsym presence test only, arm64_native.cpp:322-340, deliberately); it re-ORs TPIDR bit 48 only at guest-entry points (callers of macapk_enable_x18_preservation, e.g. arm64_native.cpp:4912, :14415, bionic_shim.cpp:5748 etc.). Neither the clone child branch (bionic_shim.cpp:49984-49997) nor `__macapk_arm64_fork` (forkwatch.cpp:266-275) calls it, and the only pthread_atfork child hook in the shim is `macapk_logcap_atfork_child` (bionic_shim.cpp:48906/48959), which is logcap, not x18. So on 26.4 the fork child either inherits TPIDR bit 48 (unknown) or has the same gap.

Important prior art: the stamp WAS upstream's mechanism until v1.0.1018 (build.sh:405-419) and the generic static x18 rewrite (arm64_native.cpp:8371-8402, default-on) has been kept alongside it; its own comment (v1.0.1020, :8378-8386) says it is "THE ONLY x18 PROTECTION" on hosts below 26.4. The rewrite is applied to the guest .text before it runs, so a fork child (COW copy of the rewritten text) has exactly that protection. Residuals named in the same comment: the all-SIMD-live "nofree" web (Subway) and anything the rewrite cannot reach (JIT-generated code, runtime-computed x18 use).

## Mitigations, ranked
1. Stamp the runtime, macapk-elfexec, and the per-app stub (build.sh:456/553 sites) with sdk 12 (link flag plat15 or vtool restamp) AND keep MACAPK_X18_REWRITE_GENERIC at its default ON (arm64_native.cpp:8401). Fork children then have precisely the protection a pre-26.4 host has today. Covers: main process, all threads, signals, exec/posix_spawn/vfork+exec, the elfexec helper image (every site except the three guest-fork rows). Residual: bionic_shim.cpp:49983, :50037 and forkwatch.cpp:268 children, limited to the rewrite's coverage. Cost: ~0 code. Evidence: k2c/k3/k4 pass, soak 0 failures; rewrite exists and is default-on. Unverified: whether a real fork-using APK (Instagram ForkJail) behaves; needs one device-style run.
2. Add a one-shot diagnostic in the two guest-fork child paths on legacy hosts (clone child branch before `return 0` at :49997, and forkwatch.cpp:269 child side): write one line to fd 2 via write(2) (async-signal-safe) saying x18 preservation is absent in this fork child. Does not fix anything, makes any real crash attributable. Cost: a few lines.
3. Refuse bare-fork guests on legacy: `MACAPK_CLONE_FORK=0` (bionic_shim.cpp:49941-49944) already turns site :49983 into -ENOSYS with no code. `__macapk_arm64_fork` (forkwatch.cpp:266) has no such knob; a gate would have to be added there. Breaks: every guest that needs a working fork child (ForkJail-style helpers, fork+execve helpers like yt-dlp/ffmpeg launchers per main.cpp:2196). Use as the safe default only if (1) tests show corruption, not as the first choice.
4. Host-side fork+exec emulation (posix_spawn instead of fork): only valid if the child's guest code is a pure dup2/close/execve sequence. The shim sees only the raw clone svc and cannot know what the child will run; ForkJail::forkAndRun runs a callback without exec. Not feasible without decoding the child, so rejected for sites :49983/:50037/forkwatch:268; an eventual special-case for known-guest-exec patterns would be app-specific.
5. vfork-based path: measured worse (k2a 0/1280 even with the stamp; the parent keeps x18, the child does not) and there is no vfork path in the runtime to retarget (clone CLONE_VM|CLONE_VFORK is already -ENOSYS). Rejected.
6. Userland restore (re-set after fork, atfork handler, TPIDR bit 48, posix_spawnattr, private entitlement): re-set survives 0 syscalls only (k5), atfork sees 0 (k6a), bit 48 is a no-op on 15.8, no spawn attribute or exported symbol exists, the private entitlement gets the binary SIGKILLed. Rejected on measurement.

## Final recommendation
GO, with mitigation 1 (+2). Stamp runtime / macapk-elfexec / stub with sdk 12 (plat15 link flag is simplest; a vtool restamp works equally) and keep the generic x18 rewrite on. Sites covered: everything except the guest fork children at bionic_shim.cpp:49983, :50037 (opt-in), forkwatch.cpp:268. Residual (Z): those children run guest code with x18 zeroed on every return to EL0 from the first instruction, protected only by the static rewrite; not fixable from userland on 15.8 (mechanism row above). The residual is real but is the same exposure upstream already ships on every pre-26.4 host, and the host-only forks (forkwatch.cpp:214/219, elfexec_main.cpp:454) are unaffected. Gate before relying on it: one real run of a fork-using APK (Instagram ForkJail path per forkwatch.cpp:22) to confirm the rewrite holds in the child; if it fails there, fall back to mitigation 3 for site :49983.
Not verified in this follow-up: XNU source path (no local tree), what AMFI logged for the private-entitlement kill, behaviour of a real guest in a fork child.
