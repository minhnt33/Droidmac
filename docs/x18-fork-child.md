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
