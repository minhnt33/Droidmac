#!/usr/bin/env bash
# x18_tripwire_test.sh -- P2-TRIPWIRE (phase 124, AC-18/AC-39): the legacy tripwire at
# guest->shim entry aborts with a log line when a thread that HAD a guest TLS block installed
# finds x18 == 0 (a real XNU wipe), installs a block instead of aborting on a thread that never
# had one (JVM/JNI-entered or guest pthread; x18 was never set), is silent for a non-zero x18
# (never compares against an expected value), is exempt for a guest fork child
# (macapk_x18_guest_fork_child_unprotected), and is inactive in the canonical variant.
#
# Uses the translator build tree's shim (cmake --build runtime/translator/build --target
# macapk-bionic-shim) because the tripwire must be present in the shim under test.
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
  echo "FAIL: shim missing at $SHIM (cmake --build runtime/translator/build --target macapk-bionic-shim)"
  exit 1
}
nm -gU "$SHIM" | grep -q ' _*_macapk_x18_tripwire$' ||
  {
    echo "FAIL: $SHIM does not export __macapk_x18_tripwire (stale build)"
    exit 1
  }

cat >"$TMP/probe.c" <<'EOF'
#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
typedef void (*tripwire_fn)(const char *);
// argv: <shim> <x18 mode: zero|wipe|odd> <fork-child flag: 0|1>
// zero = fresh thread, no TLS block ever installed; wipe = block installed, then x18 zeroed.
// A return reports "x18-after=set|zero" on stderr so the test can see the repair.
int main(int argc, char **argv) {
    if (argc != 4) return 90;
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 91; }
    tripwire_fn f = (tripwire_fn)dlsym(h, "__macapk_x18_tripwire");
    if (!f) { fprintf(stderr, "dlsym tripwire missing\n"); return 92; }
    if (argv[3][0] == '1') {
        volatile bool *flag = (volatile bool *)dlsym(h, "macapk_x18_guest_fork_child_unprotected");
        if (!flag) { fprintf(stderr, "dlsym fork flag missing\n"); return 93; }
        *flag = true;
    }
    fflush(stdout);
    fflush(stderr);
    const char *site = "probe";
    if (!strcmp(argv[2], "wipe")) {
        typedef int (*ensure_fn)(void);
        ensure_fn ensure = (ensure_fn)dlsym(h, "__macapk_x18_ensure_guest_tls");
        if (!ensure || !ensure()) { fprintf(stderr, "ensure tls failed\n"); return 94; }
    }
    if (!strcmp(argv[2], "zero") || !strcmp(argv[2], "wipe")) {
        __asm__ volatile("mov x18, xzr\n\tmov x0, %1\n\tblr %0"
                         :: "r"(f), "r"(site) : "x0", "x1", "x2", "x3", "x4", "x5", "x6", "x7",
                            "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "x16", "x17",
                            "x30", "memory", "cc");
    } else {
        // 0x1234 is deliberately not any expected TLS value: only zero may trip.
        __asm__ volatile("mov x18, %2\n\tmov x0, %1\n\tblr %0"
                         :: "r"(f), "r"(site), "r"((uint64_t)0x1234) : "x0", "x1", "x2", "x3", "x4",
                            "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15",
                            "x16", "x17", "x30", "memory", "cc");
    }
    uint64_t after;
    __asm__ volatile("mov %0, x18" : "=r"(after));
    fprintf(stderr, "x18-after=%s\n", after ? "set" : "zero");
    puts("returned");
    return 0;
}
EOF
clang -O0 "$TMP/probe.c" -o "$TMP/probe_canonical" 2>"$TMP/cc.err" || {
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

# run <variant> <x18 mode> <fork flag>: sets OUT, ERR, RC
run() {
  OUT="$("$TMP/probe_$1" "$SHIM" "$2" "$3" 2>"$TMP/err")"
  RC=$?
  ERR="$(cat "$TMP/err")"
}
LOG='\[x18\] TRIPWIRE: x18 == 0 at shim entry \(probe\) pid='

run legacy wipe 0
if [ "$RC" -eq 134 ] && printf '%s\n' "$ERR" | grep -Eq "$LOG"; then
  ok "legacy, TLS installed then x18=0 (real wipe) aborts with the tripwire log line (rc=$RC)"
else bad "legacy real wipe" "rc=$RC out=$OUT err=$ERR"; fi

run legacy zero 0
if [ "$RC" -eq 0 ] && [ "$OUT" = "returned" ] && ! printf '%s\n' "$ERR" | grep -q TRIPWIRE &&
  printf '%s\n' "$ERR" | grep -q 'x18-after=set'; then
  ok "legacy, thread that never had TLS (x18=0): no abort, TLS block installed into x18"
else bad "legacy never-installed thread" "rc=$RC out=$OUT err=$ERR"; fi

run legacy zero 1
if [ "$RC" -eq 0 ] && [ "$OUT" = "returned" ] && ! printf '%s\n' "$ERR" | grep -q TRIPWIRE; then
  ok "legacy, x18=0, guest-fork-child flag set: no abort"
else bad "legacy x18=0 fork-child" "rc=$RC out=$OUT err=$ERR"; fi

run legacy odd 0
if [ "$RC" -eq 0 ] && [ "$OUT" = "returned" ] && ! printf '%s\n' "$ERR" | grep -q TRIPWIRE; then
  ok "legacy, non-zero x18 never trips (no expected-value compare)"
else bad "legacy x18!=0" "rc=$RC out=$OUT err=$ERR"; fi

run canonical zero 0
if [ "$RC" -eq 0 ] && [ "$OUT" = "returned" ] && ! printf '%s\n' "$ERR" | grep -q TRIPWIRE; then
  ok "canonical variant: tripwire inactive"
else bad "canonical x18=0" "rc=$RC out=$OUT err=$ERR"; fi

echo "passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
