#!/usr/bin/env bash
# x18_eager_probe_test.sh -- P2-EAGER-PROBE (phase 124, AC-18): every macapk-elfexec
# process (ordinary and --macapk-forkwatch) logs exactly one
# "[x18] variant=<v> have_api=<b> survives=<b> pid=<p>" line for its own pid, and a
# shim without __macapk_x18_eager_probe is a diagnosed launch failure.
#
# macapk-elfexec is compiled from the CURRENT source into a temp dir (canonical and
# vtool-restamped legacy), so a stale runtime/build/bin does not matter for it.
# The shim is the built runtime/build/bin copy (temp copy only).
#
# Cases (designer ids): P2-01 forkwatch once per pid; P2-02 ordinary elfexec one
# line per pid; P2-03 missing export diagnostic + failure (both modes);
# P2-04 runtime startup: only a binary-level reference check (skipped when the
# built macapk-runtime predates the commit; a live pure-Java launch needs the
# orchestrator's rebuild and an app fixture, so it is NOT covered here).
set -u
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HERE/../../.." && pwd)"
BIN="$REPO/runtime/build/bin"
SHIM="$BIN/libmacapk-bionic-shim.dylib"
SRC="$REPO/runtime/translator/src"
ENT="$REPO/runtime/scripts/jit-entitlements.plist"
export DYLD_FALLBACK_LIBRARY_PATH="$REPO/thirdparty/angle-prebuilt/lib${DYLD_FALLBACK_LIBRARY_PATH:+:$DYLD_FALLBACK_LIBRARY_PATH}"
unset MACAPK_ALLOW_UNSAFE_X18 MACAPK_ELFEXEC_SHIM_DIR MACAPK_SHIM_DIR MACAPK_ELFEXEC_LOG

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

# --- build elfexec variants from current source (temp dir only)
clang++ -std=c++20 -O1 -I"$SRC" "$SRC/elfexec_main.cpp" -o "$TMP/elfexec_canonical" 2>"$TMP/cc.err" || {
  echo "FAIL: elfexec compile: $(cat "$TMP/cc.err")"
  exit 1
}
codesign -f -s - --entitlements "$ENT" "$TMP/elfexec_canonical" >/dev/null 2>&1
vtool -set-build-version macos 15.0 12.0 -replace -output "$TMP/elfexec_legacy" "$TMP/elfexec_canonical" >/dev/null 2>&1 ||
  {
    echo "FAIL: vtool restamp"
    exit 1
  }
codesign -f -s - --entitlements "$ENT" "$TMP/elfexec_legacy" >/dev/null 2>&1

# stub shim lacking the eager-probe export
echo 'int macapk_stub_unrelated(void){return 0;}' >"$TMP/stub.c"
clang -dynamiclib "$TMP/stub.c" -o "$TMP/libstub.dylib" 2>"$TMP/cc.err" || {
  echo "FAIL: stub compile: $(cat "$TMP/cc.err")"
  exit 1
}

# layout <name> <variant> <shim-file>: $TMP/<name>/macapk-elfexec next to the shim,
# sibling dylibs symlinked; mode 'ord' adds a junk sidecar ELF so ordinary mode (not
# the forkwatch/diagnostic path, which requires the sidecar ELF absent) runs.
layout() {
  local d="$TMP/$1"
  mkdir -p "$d"
  cp "$TMP/elfexec_$2" "$d/macapk-elfexec"
  cp "$3" "$d/libmacapk-bionic-shim.dylib"
  for lib in "$BIN"/lib*.dylib; do
    [ -e "$d/${lib##*/}" ] || ln -s "$lib" "$d/${lib##*/}"
  done
  if [ "$4" = ord ]; then
    mkdir -p "$d/.macapk-elfexec"
    printf 'not an elf\n' >"$d/.macapk-elfexec/macapk-elfexec"
  fi
}

# run_fw <dir>: forkwatch mode with an empty env (as spawn_helper does). Sets RC, ERRF, EPID.
run_fw() {
  ERRF="$1/fw.err"
  : >"$ERRF"
  sleep 3 &
  local app=$!
  env -i DYLD_FALLBACK_LIBRARY_PATH="$DYLD_FALLBACK_LIBRARY_PATH" \
    sh -c 'echo $$ >"$1/fw.pid"; exec "$1/macapk-elfexec" --macapk-forkwatch "$2" 3</dev/null' _ "$1" "$app" 2>"$ERRF"
  RC=$?
  EPID="$(cat "$1/fw.pid")"
  kill "$app" 2>/dev/null
  wait "$app" 2>/dev/null
}

# run_ord <dir>: ordinary mode; diagnostics go to the redirected log. Sets RC, LOGF, EPID.
run_ord() {
  LOGF="$1/ord.log"
  : >"$LOGF"
  env -i DYLD_FALLBACK_LIBRARY_PATH="$DYLD_FALLBACK_LIBRARY_PATH" MACAPK_ELFEXEC_SHIM_DIR="$1" MACAPK_ELFEXEC_LOG="$LOGF" \
    sh -c 'echo $$ >"$1/ord.pid"; exec "$1/macapk-elfexec"' _ "$1" >/dev/null 2>&1
  RC=$?
  EPID="$(cat "$1/ord.pid")"
}

count_x18() { grep -c '^\[x18\] variant=' "$1"; }

for v in canonical legacy; do
  # --- P2-01: forkwatch logs exactly one complete [x18] line carrying the elfexec pid
  layout "fw_$v" "$v" "$SHIM" fw
  run_fw "$TMP/fw_$v"
  n="$(count_x18 "$ERRF")"
  if [ "$RC" -eq 0 ] && [ "$n" -eq 1 ] &&
    grep -Eqx "\[x18\] variant=$v have_api=[01] survives=[01] pid=$EPID" "$ERRF"; then
    ok "P2-01 forkwatch ($v) logs exactly one [x18] line for its own pid"
  else bad "P2-01 forkwatch ($v)" "rc=$RC lines=$n epid=$EPID stderr=$(cat "$ERRF")"; fi

  # --- P2-02: ordinary elfexec logs exactly one [x18] line for its pid
  layout "ord_$v" "$v" "$SHIM" ord
  run_ord "$TMP/ord_$v"
  n="$(count_x18 "$LOGF")"
  if [ "$n" -eq 1 ] &&
    grep -Eqx "\[x18\] variant=$v have_api=[01] survives=[01] pid=$EPID" "$LOGF"; then
    ok "P2-02 ordinary elfexec ($v) logs exactly one [x18] line for its own pid"
  else bad "P2-02 ordinary elfexec ($v)" "rc=$RC lines=$n epid=$EPID log=$(cat "$LOGF")"; fi
done

# --- P2-03: shim without the export -> diagnostic naming it and a failing launch
layout miss_fw canonical "$TMP/libstub.dylib" fw
run_fw "$TMP/miss_fw"
if [ "$RC" -ne 0 ] && grep -Fq "__macapk_x18_eager_probe" "$ERRF"; then
  ok "P2-03 forkwatch with a shim missing the eager-probe export fails with a diagnostic"
else bad "P2-03 forkwatch missing export" "rc=$RC stderr=$(cat "$ERRF")"; fi
layout miss_ord canonical "$TMP/libstub.dylib" ord
run_ord "$TMP/miss_ord"
if [ "$RC" -ne 0 ] && grep -Fq "__macapk_x18_eager_probe" "$LOGF"; then
  ok "P2-03 ordinary elfexec with a shim missing the eager-probe export fails with a diagnostic"
else bad "P2-03 ordinary missing export" "rc=$RC log=$(cat "$LOGF")"; fi

# --- P2-04 (partial): built runtime binaries reference the eager probe
for r in macapk-runtime macapk-runtime-legacy; do
  if ! strings - "$BIN/$r" | grep -Fq "__macapk_x18_eager_probe"; then
    skp "P2-04 $r references the eager probe" "built binary predates the commit; needs orchestrator rebuild"
  else ok "P2-04 $r references __macapk_x18_eager_probe"; fi
done

echo "passed=$pass failed=$fail skipped=$skip"
[ $fail -eq 0 ]
