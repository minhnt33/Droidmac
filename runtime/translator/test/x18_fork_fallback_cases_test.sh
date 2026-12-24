#!/usr/bin/env bash
# P2-FORK-FALLBACK (AC-40) black-box cases, driven through the guest fixture
# (fork_tls) on macapk-elfexec-legacy / macapk-elfexec. Every assertion is on
# observable output: fixture stdout, shim stderr, exit code.
#
# Usage: x18_fork_fallback_cases_test.sh [REPO_ROOT]
#   REPO_ROOT (default: this script's repo) supplies the built shim
#   (runtime/translator/build/libmacapk-bionic-shim.dylib) and, when present,
#   the bundle (build/dist/Droidmac.app). The fork_tls fixture always comes from
#   this script's own repo. Overrides: MACAPK_BIN_DIR, MACAPK_SHIM_BUILT.
# Exit: 0 all PASS, 1 any FAIL, 2 setup problem (nothing was verified).
set -u
here="$(cd "$(dirname "$0")" && pwd)"
self_repo="$(cd "$here/../../.." && pwd)"
root="$self_repo"
if [ $# -ge 1 ]; then root="$(cd "$1" && pwd)" || {
  echo "SETUP: bad repo root $1" >&2
  exit 2
}; fi

fixture="$here/guest_fork/build/fork_tls"
if [ ! -x "$fixture" ]; then
  bash "$here/guest_fork/build_fixture.sh" >/dev/null 2>&1 || true
fi
[ -x "$fixture" ] || {
  echo "SETUP: fork_tls fixture missing/unbuildable" >&2
  exit 2
}

bin="${MACAPK_BIN_DIR:-}"
if [ -z "$bin" ]; then
  for d in "$root/build/dist/Droidmac.app/Contents/bin" "$self_repo/build/dist/Droidmac.app/Contents/bin"; do
    [ -x "$d/macapk-elfexec-legacy" ] && [ -x "$d/macapk-elfexec" ] && {
      bin="$d"
      break
    }
  done
fi
[ -n "$bin" ] && [ -x "$bin/macapk-elfexec-legacy" ] && [ -x "$bin/macapk-elfexec" ] ||
  {
    echo "SETUP: macapk-elfexec{,-legacy} not found (set MACAPK_BIN_DIR)" >&2
    exit 2
  }
res="$(dirname "$bin")/Resources"
built="${MACAPK_SHIM_BUILT:-$root/runtime/translator/build/libmacapk-bionic-shim.dylib}"
[ -f "$built" ] || {
  echo "SETUP: built shim not found: $built" >&2
  exit 2
}
[ -f "$res/libGLESv2.dylib" ] && [ -f "$res/libEGL.dylib" ] ||
  {
    echo "SETUP: ANGLE libs missing in $res" >&2
    exit 2
  }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
shim="$tmp/shim"
mkdir -p "$shim"
cp "$bin"/lib*.dylib "$res/libEGL.dylib" "$res/libGLESv2.dylib" "$built" "$shim/"
codesign --force --sign - "$shim/libmacapk-bionic-shim.dylib" 2>/dev/null ||
  {
    echo "SETUP: ad-hoc re-sign failed" >&2
    exit 2
  }
for v in macapk-elfexec-legacy macapk-elfexec; do
  mkdir -p "$tmp/$v.d/.macapk-elfexec"
  cp "$bin/$v" "$tmp/$v.d/$v"
  cp "$fixture" "$tmp/$v.d/.macapk-elfexec/$v"
done

export DYLD_FALLBACK_LIBRARY_PATH="$self_repo/thirdparty/angle-prebuilt/lib"
pass=0
fail=0
ok() {
  echo "PASS: $1"
  pass=$((pass + 1))
}
bad() {
  echo "FAIL: $1 -- $2"
  fail=$((fail + 1))
}

REFUSE_RE='^\[x18\] guest fork refused on legacy variant \(fork child would lose x18\) pid=[0-9]+'
# run <variant> <fixture-arg> [VAR=val ...]  -> sets rc, $tmp/out, $tmp/err
run() {
  local variant="$1" arg="$2"
  shift 2
  env MACAPK_FORK_WATCHER=0 "$@" MACAPK_ELFEXEC_SHIM_DIR="$shim" \
    "$tmp/$variant.d/$variant" "$arg" >"$tmp/out" 2>"$tmp/err" &
  local pid=$!
  (
    sleep 60
    kill -9 "$pid" 2>/dev/null
  ) &
  local wd=$!
  wait "$pid"
  rc=$?
  kill "$wd" 2>/dev/null
  wait "$wd" 2>/dev/null
}
count() { grep -Ec "$1" "$tmp/err"; }
detail() { echo "rc=$rc out=[$(tr '\n' '|' <"$tmp/out")] err=[$(head -c 600 "$tmp/err" | tr '\n' '|')]"; }
nochild() { ! grep -Eq '^(\[x18\] guest fork child|CHILD-RAN-GUEST-CODE)' "$tmp/err"; }

L=macapk-elfexec-legacy
M=macapk-elfexec

# 1. legacy fork() refused: -1/EAGAIN(11), one plain refusal line, no signal, no child.
run $L 200
if [ $rc -eq 5 ] && grep -q 'fork() = -1 errno=11' "$tmp/out" &&
  [ "$(count "$REFUSE_RE\$")" = 1 ] && [ "$(count 'path=')" = 0 ] && nochild; then
  ok "legacy fork(): -1/EAGAIN, exactly one refusal line without path=, no signal, no child"
else bad "legacy fork refusal" "$(detail)"; fi

# 2. legacy ptrace-emu clone(0) with pairip surface: refused with path suffix.
run $L clone0 MACAPK_PTRACE_EMU=1 MACAPK_PAIRIP_APP=1
if [ $rc -eq 5 ] && grep -q 'clone(0) = -1 errno=11' "$tmp/out" &&
  [ "$(count "$REFUSE_RE path=ptrace-emu\$")" = 1 ] && nochild; then
  ok "legacy ptrace-emu clone(0)+pairip: -1/EAGAIN, path=ptrace-emu line, no guest child code"
else bad "legacy ptrace-emu refusal" "$(detail)"; fi

# 3. legacy ptrace-emu without pairip surface: branch not reached, no refusal line.
run $L clone0 MACAPK_PTRACE_EMU=1
if [ "$(count 'guest fork refused')" = 0 ] && nochild && [ $rc -lt 128 ]; then
  ok "legacy ptrace-emu without pairip surface: no ptrace-emu refusal line"
else bad "legacy ptrace-emu w/o surface" "$(detail)"; fi

# 4a. legacy clone(SIGCHLD) default: not forked (-ENOSYS = 38).
run $L clone17
if grep -q 'clone(SIGCHLD) = -1 errno=38' "$tmp/out" &&
  [ "$(count 'clone\(flags=0x11\) -> fork\(\)')" = 0 ] && nochild; then
  ok "legacy clone(SIGCHLD) default: not forked (-ENOSYS)"
else bad "legacy clone default" "$(detail)"; fi

# 4b. legacy clone(SIGCHLD) with explicit MACAPK_CLONE_FORK=1: forks.
run $L clone17 MACAPK_CLONE_FORK=1
if [ "$(count 'clone\(flags=0x11\) -> fork\(\) -> child pid [0-9]+')" -ge 1 ] &&
  ! grep -q 'errno=38' "$tmp/out"; then
  ok "legacy clone(SIGCHLD) with MACAPK_CLONE_FORK=1: forks (explicit env wins)"
else bad "legacy explicit CLONE_FORK=1" "$(detail)"; fi

# 5. legacy explicit MACAPK_CLONE_FORK=0: not forked.
run $L clone17 MACAPK_CLONE_FORK=0
if grep -q 'clone(SIGCHLD) = -1 errno=38' "$tmp/out" &&
  [ "$(count 'clone\(flags=0x11\) -> fork\(\)')" = 0 ]; then
  ok "legacy explicit MACAPK_CLONE_FORK=0: not forked"
else bad "legacy CLONE_FORK=0" "$(detail)"; fi

# 6. modern fork(): no refusal, actually forks (fixture does not see a failed fork).
run $M 200 MACAPK_ALLOW_UNSAFE_X18=1
if [ "$(count 'guest fork refused')" = 0 ] && ! grep -q 'fork() = -1' "$tmp/out" && [ $rc -ne 5 ] && [ $rc -ne 3 ]; then
  ok "modern fork(): no refusal line, forks"
else bad "modern fork" "$(detail)"; fi

# 7. modern ptrace-emu clone(0)+pairip: no refusal line, fork not failed with EAGAIN.
run $M clone0 MACAPK_ALLOW_UNSAFE_X18=1 MACAPK_PTRACE_EMU=1 MACAPK_PAIRIP_APP=1
if [ "$(count 'guest fork refused')" = 0 ] && ! grep -q 'clone(0) = -1' "$tmp/out" && [ $rc -ne 5 ]; then
  ok "modern ptrace-emu clone(0): no refusal line"
else bad "modern ptrace-emu" "$(detail)"; fi

echo "passed=$pass failed=$fail"
[ $fail -eq 0 ]
