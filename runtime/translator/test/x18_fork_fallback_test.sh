#!/usr/bin/env bash
# P2-FORK-FALLBACK (AC-40): on the legacy variant a guest fork is refused with
# EAGAIN and a refusal line, on every fork path; MACAPK_CLONE_FORK=1 still wins.
# Part 1 is a host probe of the forkwatch TU. Part 2 drives the fork_tls guest
# fixture through macapk-elfexec-legacy with a freshly built shim, and SKIPs when
# the bundle libs, the NDK or the built shim are missing.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
smoke="$here/guest_fork/run_fork_smoke.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pass=0
fail=0
skip=0
ok() {
  echo "PASS: $1"
  pass=$((pass + 1))
}
bad() {
  echo "FAIL: $1 -- $2"
  fail=$((fail + 1))
}
skp() {
  echo "SKIP: $1 -- $2"
  skip=$((skip + 1))
}

cat >"$tmp/probe.cpp" <<'CPP'
#include "x18_fork.h"
#include <cerrno>
#include <cstdio>
#include <sys/wait.h>
#include <unistd.h>
extern "C" pid_t __macapk_arm64_fork();
int main(int, char** argv) {
    if (argv[1][0] == 'r') {            // refusal line preserves errno, takes a suffix
        errno = 77;
        macapk_x18_log_fork_refused(" path=ptrace-emu");
        return errno == 77 ? 0 : 1;
    }
    pid_t child = __macapk_arm64_fork();
    if (child < 0) return errno == 11 ? 20 : 21;
    if (!child) _exit(0);
    int status;
    waitpid(child, &status, 0);
    return 0;
}
CPP
clang++ -std=c++17 -I"$here/../src" "$tmp/probe.cpp" "$here/../src/bionic_shim_forkwatch.cpp" -o "$tmp/modern" 2>"$tmp/cc.err" ||
  {
    echo "FAIL: probe build: $(head -5 "$tmp/cc.err")"
    exit 1
  }
vtool -set-build-version macos 15.0 12.0 -replace -output "$tmp/legacy" "$tmp/modern" && codesign -f -s - "$tmp/legacy" 2>/dev/null
export MACAPK_FORK_WATCHER=0

"$tmp/legacy" refuse-fmt 2>"$tmp/e"
rc=$?
if [ $rc -eq 0 ] && grep -Eq '^\[x18\] guest fork refused on legacy variant \(fork child would lose x18\) pid=[0-9]+ path=ptrace-emu$' "$tmp/e"; then
  ok "refusal line carries the path suffix and preserves errno"
else bad "refusal line" "rc=$rc $(cat "$tmp/e")"; fi

"$tmp/legacy" fork 2>"$tmp/e"
rc=$?
if [ $rc -eq 20 ] && grep -Eq '^\[x18\] guest fork refused on legacy variant \(fork child would lose x18\) pid=[0-9]+$' "$tmp/e" &&
  [ "$(wc -l <"$tmp/e" | tr -d ' ')" = 1 ]; then
  ok "legacy __macapk_arm64_fork returns -1/EAGAIN with exactly one refusal line"
else bad "legacy fork refusal" "rc=$rc $(cat "$tmp/e")"; fi

"$tmp/modern" fork 2>"$tmp/e"
rc=$?
if [ $rc -eq 0 ] && [ ! -s "$tmp/e" ]; then
  ok "modern __macapk_arm64_fork still forks, no output"
else bad "modern fork" "rc=$rc $(cat "$tmp/e")"; fi

# Part 2: guest fixture.
bin="${MACAPK_BIN_DIR:-$repo/build/dist/Droidmac.app/Contents/bin}"
res="$(dirname "$bin")/Resources"
built="$here/../build/libmacapk-bionic-shim.dylib"
if [ ! -x "$bin/macapk-elfexec-legacy" ] || [ ! -f "$res/libGLESv2.dylib" ] || [ ! -f "$built" ]; then
  skp "guest fixture" "need $bin/macapk-elfexec-legacy, Resources ANGLE libs and a built $built"
elif ! { [ -x "$here/guest_fork/build/fork_tls" ] || bash "$here/guest_fork/build_fixture.sh" >/dev/null 2>&1; }; then
  skp "guest fixture" "fork_tls fixture not buildable (no NDK)"
else
  shim="$tmp/shim"
  mkdir -p "$shim"
  cp "$bin"/lib*.dylib "$res/libEGL.dylib" "$res/libGLESv2.dylib" "$built" "$shim/"
  codesign --force --sign - "$shim/libmacapk-bionic-shim.dylib" 2>/dev/null
  smoke() { env MACAPK_BIN_DIR="$bin" MACAPK_SHIM_DIR="$shim" "$@" bash "$smoke" >"$tmp/s.out" 2>&1; }

  smoke FORK_EXPECT=refuse
  rc=$?
  [ $rc -eq 0 ] && ok "guest fork() refused on legacy (-1/EAGAIN, line, no signal)" || bad "guest fork()" "rc=$rc $(grep -E 'FAIL|errno|refused' "$tmp/s.out")"

  smoke MACAPK_PTRACE_EMU=1 MACAPK_PAIRIP_APP=1 FORK_MODE=clone0 FORK_EXPECT=refuse FORK_REFUSE_PATH=ptrace-emu
  rc=$?
  [ $rc -eq 0 ] && ok "ptrace-emu clone(0) refused on legacy with path=ptrace-emu" || bad "ptrace-emu refusal" "rc=$rc $(grep -E 'FAIL|errno|refused' "$tmp/s.out")"

  smoke MACAPK_PTRACE_EMU=1 FORK_MODE=clone0 FORK_EXPECT=refuse
  rc=$?
  if ! grep -q "path=ptrace-emu" "$tmp/s.out"; then
    ok "ptrace-emu without the pairip surface is not the refusing branch"
  else bad "surface gate" "ptrace-emu refusal fired without MACAPK_PAIRIP_APP (rc=$rc)"; fi

  smoke FORK_MODE=clone17 FORK_EXPECT=refuse
  rc=$?
  if [ $rc -ne 0 ] && grep -q 'errno=38' "$tmp/s.out" && grep -q 'UNIMPLEMENTED -> -ENOSYS' "$tmp/s.out"; then
    ok "legacy default for clone(SIGCHLD) is -ENOSYS (MACAPK_CLONE_FORK default off)"
  else bad "legacy clone default" "rc=$rc $(cat "$tmp/s.out")"; fi

  smoke FORK_MODE=clone17 MACAPK_CLONE_FORK=1
  rc=$?
  if grep -q 'clone(flags=0x11) -> fork() -> child pid' "$tmp/s.out"; then
    ok "explicit MACAPK_CLONE_FORK=1 still forks on legacy (child pid logged)"
  else bad "explicit CLONE_FORK=1" "rc=$rc $(cat "$tmp/s.out")"; fi
fi

echo "passed=$pass failed=$fail skipped=$skip"
[ $fail -eq 0 ]
