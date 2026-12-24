#!/usr/bin/env bash
# x18_gate_test.sh -- host-gate tests for the survival-only x18 capability gate
# (phase 124 P2-GATE, AC-18). Exits 0 only if every non-skipped case passes.
#
# A tiny C probe is built twice: canonical (host SDK stamp, >= 13) and legacy
# (vtool-restamped to sdk 12.0). It dlopens libmacapk-bionic-shim.dylib and
# either calls the exported __macapk_x18_eager_probe or goes through the lazy
# gate (__macapk_arm64_native_load -> prelude load). Only temp copies are made.
#
# Cases (designer ids): P2-GATE-01 legacy accepts; P2-GATE-02 canonical lazy
# refusal; P2-GATE-04 eager diagnostics line + variant from the main exe.
# Not covered: P2-GATE-03 (needs an API-exposing host fixture with call
# counter), P2-GATE-05 (needs the Android guest runtime to fork translated code).
set -u
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HERE/../../.." && pwd)"
BIN="$REPO/runtime/build/bin"
SHIM="$BIN/libmacapk-bionic-shim.dylib"
ENT="$REPO/runtime/scripts/jit-entitlements.plist"
export DYLD_FALLBACK_LIBRARY_PATH="$REPO/thirdparty/angle-prebuilt/lib${DYLD_FALLBACK_LIBRARY_PATH:+:$DYLD_FALLBACK_LIBRARY_PATH}"
unset MACAPK_ALLOW_UNSAFE_X18

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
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

[ -f "$SHIM" ] || {
  echo "FAIL: shim missing at $SHIM (run runtime/scripts/build.sh)"
  exit 1
}

cat >"$TMP/probe.c" <<'EOF'
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc != 3) return 90;
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 91; }
    printf("probe_pid=%d\n", (int)getpid());
    fflush(stdout);
    if (!strcmp(argv[2], "eager")) {
        int (*f)(void) = (int (*)(void))dlsym(h, "__macapk_x18_eager_probe");
        if (!f) { fprintf(stderr, "dlsym eager missing\n"); return 92; }
        f();
        return 0;
    }
    void *(*ld)(const void *, size_t, const char *) =
        (void *(*)(const void *, size_t, const char *))dlsym(h, "__macapk_arm64_native_load");
    if (!ld) { fprintf(stderr, "dlsym load missing\n"); return 93; }
    void *r = ld(NULL, 0, "x18gate");
    printf("load_result=%s\n", r ? "nonnull" : "null");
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

sdk_of() { vtool -show-build "$1" | awk '$1=="sdk"{print $2}'; }
[ "$(sdk_of "$TMP/probe_legacy")" = "12.0" ] || {
  echo "FAIL: legacy copy not stamped sdk 12.0"
  exit 1
}
sdk_c="$(sdk_of "$TMP/probe_canonical")"
case "$sdk_c" in 1[3-9].* | [2-9][0-9].*) ;; *)
  echo "FAIL: canonical probe sdk $sdk_c is not >= 13"
  exit 1
  ;;
esac

# run <variant> <mode>: sets OUT, ERR, RC, PID (never leaves stale values)
run() {
  OUT="$("$TMP/probe_$1" "$SHIM" "$2" 2>"$TMP/err")"
  RC=$?
  ERR="$(cat "$TMP/err")"
  PID="$(printf '%s\n' "$OUT" | sed -n 's/^probe_pid=//p')"
}

# On macOS 26.4+ canonical builds may legitimately survive; refusal cases then do not apply.
major="$(sw_vers -productVersion | cut -d. -f1)"
minor="$(sw_vers -productVersion | cut -d. -f2)"
canonical_expected_refuse=1
if [ "$major" -gt 26 ] || { [ "$major" -eq 26 ] && [ "${minor:-0}" -ge 4 ]; }; then canonical_expected_refuse=0; fi

# --- P2-GATE-01 + P2-GATE-04: legacy eager probe accepts, diagnostic line shape
run legacy eager
if [ $RC -eq 0 ] && [ -n "$PID" ] && printf '%s\n' "$ERR" | grep -Fxq "[x18] variant=legacy have_api=0 survives=1 pid=$PID" &&
  ! printf '%s\n' "$ERR" | grep -q "FATAL"; then
  ok "legacy eager probe logs variant=legacy survives=1 with the invoking pid and no refusal"
else bad "legacy eager probe" "rc=$RC pid=$PID stderr=$ERR"; fi

# --- P2-GATE-04: canonical eager probe reports variant from main exe, survives=0, refusal names variant
if [ $canonical_expected_refuse -eq 1 ]; then
  run canonical eager
  if [ $RC -eq 0 ] && [ -n "$PID" ] && printf '%s\n' "$ERR" | grep -Fxq "[x18] variant=canonical have_api=0 survives=0 pid=$PID" &&
    printf '%s\n' "$ERR" | grep -F "FATAL" | grep -Fq "variant=canonical"; then
    ok "canonical eager probe logs variant=canonical survives=0 and a FATAL refusal naming the variant"
  else bad "canonical eager probe" "rc=$RC pid=$PID stderr=$ERR"; fi
else skp "canonical eager probe" "host macOS $major.$minor may preserve x18 for canonical builds"; fi

# --- P2-GATE-02: lazy gate (no eager probe) refuses canonical, loader returns null
if [ $canonical_expected_refuse -eq 1 ]; then
  run canonical lazy
  if printf '%s\n' "$OUT" | grep -Fxq "load_result=null" &&
    printf '%s\n' "$ERR" | grep -F "FATAL" | grep -Fq "variant=canonical" &&
    printf '%s\n' "$ERR" | grep -Fq "[x18] variant=canonical have_api=0 survives=0 pid=$PID"; then
    ok "canonical lazy load gate refuses with a FATAL diagnostic naming variant=canonical"
  else bad "canonical lazy gate" "rc=$RC out=$OUT stderr=$ERR"; fi
else skp "canonical lazy gate" "host macOS $major.$minor may preserve x18 for canonical builds"; fi

# --- P2-GATE-01: lazy gate on legacy build is not refused (survival-only, API absence irrelevant)
run legacy lazy
if printf '%s\n' "$ERR" | grep -Fq "[x18] variant=legacy have_api=0 survives=1 pid=$PID" &&
  ! printf '%s\n' "$ERR" | grep -q "FATAL"; then
  ok "legacy lazy load gate accepts the host (survives=1, no FATAL) despite have_api=0"
else bad "legacy lazy gate" "rc=$RC out=$OUT stderr=$ERR"; fi

echo "passed=$pass failed=$fail skipped=$skip"
[ $fail -eq 0 ]
