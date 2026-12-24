#!/usr/bin/env bash
# x18_tripwire_cases_test.sh -- P2-TRIPWIRE (AC-18/AC-39) contract cases, independent of
# x18_tripwire_test.sh: (1) legacy x18==0 aborts with the log line; (2) fork-child flag set
# exempts; (3) any non-zero x18 never trips (two distinct values, no expected-value compare);
# (4) MACAPK_X18_TRIPWIRE_RANGE is a debug-only opt-in; (5) canonical variant inactive.
set -u
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HERE/../../.." && pwd)"
SHIM="${MACAPK_TRIPWIRE_SHIM:-$REPO/runtime/translator/build/libmacapk-bionic-shim.dylib}"
ENT="$REPO/runtime/scripts/jit-entitlements.plist"
export DYLD_FALLBACK_LIBRARY_PATH="$REPO/thirdparty/angle-prebuilt/lib${DYLD_FALLBACK_LIBRARY_PATH:+:$DYLD_FALLBACK_LIBRARY_PATH}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
pass=0
ok() {
  echo "PASS: $1"
  pass=$((pass + 1))
}
bad() {
  echo "FAIL: $1 -- $2"
  fail=$((fail + 1))
}

[ -f "$SHIM" ] || {
  echo "FAIL: shim missing at $SHIM"
  exit 1
}
nm -gU "$SHIM" | grep -q ' _*_macapk_x18_tripwire$' ||
  {
    echo "FAIL: $SHIM does not export __macapk_x18_tripwire"
    exit 1
  }

cat >"$TMP/probe.c" <<'EOF'
#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
typedef void (*tripwire_fn)(const char *);
// argv: <shim> <x18 value, decimal or 0x..> <fork-child flag 0|1> [install]
// "install" first installs a guest TLS block on this thread (so x18==0 afterwards is a real wipe).
int main(int argc, char **argv) {
    if (argc != 4 && argc != 5) return 90;
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) return 91;
    tripwire_fn f = (tripwire_fn)dlsym(h, "__macapk_x18_tripwire");
    if (!f) return 92;
    if (argv[3][0] == '1') {
        volatile bool *flag = (volatile bool *)dlsym(h, "macapk_x18_guest_fork_child_unprotected");
        if (!flag) return 93;
        *flag = true;
    }
    if (argc == 5) {
        typedef int (*ensure_fn)(void);
        ensure_fn ensure = (ensure_fn)dlsym(h, "__macapk_x18_ensure_guest_tls");
        if (!ensure || !ensure()) return 94;
    }
    uint64_t v = strtoull(argv[2], 0, 0);
    const char *site = "cases-site";
    fflush(stdout); fflush(stderr);
    __asm__ volatile("mov x18, %2\n\tmov x0, %1\n\tblr %0"
                     :: "r"(f), "r"(site), "r"(v) : "x0", "x1", "x2", "x3", "x4", "x5", "x6",
                        "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "x16",
                        "x17", "x30", "memory", "cc");
    uint64_t after;
    __asm__ volatile("mov %0, x18" : "=r"(after));
    fprintf(stderr, "x18-after=%s\n", after ? "set" : "zero");
    puts("returned");
    return 0;
}
EOF
clang -O0 "$TMP/probe.c" -o "$TMP/probe_canonical" 2>"$TMP/cc.err" ||
  {
    echo "FAIL: probe compile: $(cat "$TMP/cc.err")"
    exit 1
  }
codesign -f -s - --entitlements "$ENT" "$TMP/probe_canonical" >/dev/null 2>&1
vtool -set-build-version macos 15.0 12.0 -replace -output "$TMP/probe_legacy" "$TMP/probe_canonical" >/dev/null 2>&1 ||
  {
    echo "FAIL: vtool restamp"
    exit 1
  }
codesign -f -s - --entitlements "$ENT" "$TMP/probe_legacy" >/dev/null 2>&1

# run <variant> <x18> <flag> [ENV=VAL...]: sets OUT ERR RC. INSTALL=install (set by the caller)
# makes the probe install a guest TLS block first.
INSTALL=""
run() {
  local v="$1" x="$2" f="$3"
  shift 3
  OUT="$(
    unset MACAPK_X18_TRIPWIRE_RANGE
    for kv in "$@"; do export "${kv?}"; done
    "$TMP/probe_$v" "$SHIM" "$x" "$f" $INSTALL 2>"$TMP/err"
  )"
  RC=$?
  ERR="$(cat "$TMP/err")"
}
silent() { [ "$RC" -eq 0 ] && [ "$OUT" = "returned" ] && ! printf '%s\n' "$ERR" | grep -q TRIPWIRE; }

# 1. x18==0 after a guest TLS block was installed on the thread (real wipe) aborts (SIGABRT)
# with the log line naming the site.
INSTALL=install
run legacy 0 0
INSTALL=""
if [ "$RC" -eq 134 ] && printf '%s\n' "$ERR" | grep -Eq '\[x18\] TRIPWIRE: x18 == 0 at shim entry \(cases-site\) pid=[0-9]+'; then
  ok "legacy x18=0 aborts with log line"
else bad "legacy zero" "rc=$RC out=$OUT err=$ERR"; fi

# 1b. x18==0 on a thread that never had a TLS block (JVM/JNI-entered): no abort, block installed.
run legacy 0 0
if silent && printf '%s\n' "$ERR" | grep -q 'x18-after=set'; then
  ok "never-installed thread: no abort, x18 repaired"
else bad "never-installed thread" "rc=$RC out=$OUT err=$ERR"; fi

# 2. Fork-child flag set: the same zeroed x18 does not abort.
run legacy 0 1
if silent; then ok "fork-child flag exempts zeroed x18"; else bad "fork-child exempt" "rc=$RC out=$OUT err=$ERR"; fi

# 3. Non-zero x18 never compared to an expected value: two unrelated values both pass.
run legacy 0x1234 0
s1=0
silent && s1=1
run legacy 0x7f00deadbeef0 0
if [ "$s1" -eq 1 ] && silent; then ok "non-zero x18 values never trip"; else bad "non-zero x18" "s1=$s1 rc=$RC err=$ERR"; fi

# 4. Debug range flag never makes the zero check weaker and never fires without a guest TLS
# block to compare against (a bare probe has none): zero still aborts, non-zero stays silent.
INSTALL=install
run legacy 0 0 MACAPK_X18_TRIPWIRE_RANGE=1
INSTALL=""
zero_rc=$RC
run legacy 0x1234 0 MACAPK_X18_TRIPWIRE_RANGE=1
if [ "$zero_rc" -eq 134 ] && silent; then
  ok "MACAPK_X18_TRIPWIRE_RANGE=1 keeps zero abort, no false trip without a TLS block"
else bad "range debug flag" "zero_rc=$zero_rc rc=$RC err=$ERR"; fi

# 5. Canonical variant: tripwire inactive even for x18==0.
run canonical 0 0
if silent; then ok "canonical variant inactive"; else bad "canonical" "rc=$RC out=$OUT err=$ERR"; fi

echo "passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
