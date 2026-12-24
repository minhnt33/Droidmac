#!/usr/bin/env bash
# Independent AC-39 cases (P2-FORK-DIAG): exactly-one-line, modern silence,
# flag set even with fd 2 closed, unknown SDK (0) not legacy, generic rewrite ungated.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../src"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/probe.cpp" <<'CPP'
#include "x18_fork.h"
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <unistd.h>
#include <sys/wait.h>
extern "C" pid_t __macapk_arm64_fork();
int main(int, char** argv) {
    if (!strcmp(argv[1], "classify")) {  // AC39-05 classifier
        if (macapk_x18_legacy_sdk(0)) return 10;
        if (!macapk_x18_legacy_sdk(12u << 16)) return 11;
        if (macapk_x18_legacy_sdk(13u << 16)) return 12;
        return 0;
    }
    if (!strcmp(argv[1], "closed")) close(2);   // AC39-04
    pid_t child = __macapk_arm64_fork();
    if (child < 0) return errno == 11 ? 30 : 1;   // 30 = refused with EAGAIN (legacy fallback)
    // child reports its flag via exit code: 20 = set, 21 = clear
    if (!child) _exit(macapk_x18_guest_fork_child_unprotected.load() ? 20 : 21);
    int st;
    if (waitpid(child, &st, 0) != child || !WIFEXITED(st)) return 2;
    if (macapk_x18_guest_fork_child_unprotected.load()) return 4;  // parent unaffected
    return WEXITSTATUS(st);  // propagate child's flag state
}
CPP
clang++ -std=c++17 -I"$src" "$tmp/probe.cpp" "$src/bionic_shim_forkwatch.cpp" -o "$tmp/modern"
vtool -set-build-version macos 15.0 12.0 -replace -output "$tmp/legacy" "$tmp/modern"
codesign -f -s - "$tmp/legacy"
export MACAPK_FORK_WATCHER=0

rc() {
  set +e
  "$@"
  local r=$?
  set -e
  echo $r
}

# AC39-01 (superseded by P2-FORK-FALLBACK): a legacy guest fork is refused, so
# exactly one refusal line replaces the child diagnostic; the child-flag sites
# stay for the explicit MACAPK_CLONE_FORK=1 clone path (counted below).
r=$(rc "$tmp/legacy" run 2>"$tmp/err")
[ "$r" = 30 ] || {
  echo "FAIL legacy rc=$r"
  exit 1
}
[ "$(wc -l <"$tmp/err" | tr -d ' ')" = 1 ] || {
  echo "FAIL: not exactly one line"
  cat "$tmp/err"
  exit 1
}
grep -Eq '^\[x18\] guest fork refused on legacy variant \(fork child would lose x18\) pid=[0-9]+$' "$tmp/err" || {
  echo "FAIL format"
  exit 1
}
echo "PASS AC39-01 legacy one line"

# AC39-03: modern -> silent, flag clear in both
r=$(rc "$tmp/modern" run 2>"$tmp/err")
[ "$r" = 21 ] || {
  echo "FAIL modern rc=$r"
  exit 1
}
[ ! -s "$tmp/err" ] || {
  echo "FAIL modern emitted"
  cat "$tmp/err"
  exit 1
}
echo "PASS AC39-03 modern silent"

# AC39-04: closed fd 2 -> the refusal still returns -1/EAGAIN, no crash
r=$(rc "$tmp/legacy" closed 2>/dev/null)
[ "$r" = 30 ] || {
  echo "FAIL closed-stderr rc=$r"
  exit 1
}
echo "PASS AC39-04 refusal with stderr closed"

# AC39-05: unknown/boundary SDK classification
r=$(rc "$tmp/modern" classify)
[ "$r" = 0 ] || {
  echo "FAIL classify rc=$r"
  exit 1
}
echo "PASS AC39-05 classifier"

# Static: 3 sites; generic rewrite head not gated on have_api / gate result
n=$(cat "$src/bionic_shim.cpp" "$src/bionic_shim_forkwatch.cpp" | grep -c 'guest fork child: x18 unprotected')
[ "$n" = 3 ] || {
  echo "FAIL site count $n"
  exit 1
}
start=$(grep -n '^void Image::install_x18_generic_rewrite()' "$src/arm64_native.cpp" | cut -d: -f1)
[ -n "$start" ] || {
  echo "FAIL: rewrite fn not found"
  exit 1
}
if awk -v s="$start" 'NR>=s && NR<=s+40' "$src/arm64_native.cpp" | grep -Eq 'have_api|gate_result|x18_gate'; then
  echo "FAIL: generic rewrite gated on have_api/gate"
  exit 1
fi
echo "PASS generic rewrite ungated (first 40 lines)"
