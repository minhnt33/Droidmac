#!/usr/bin/env bash
# P2-FORK-SMOKE (AC-40): run the fork_tls guest fixture on the LEGACY build
# through macapk-elfexec-legacy standalone. elfexec runs the sidecar ELF at
# <dir>/.macapk-elfexec/<own name>, so the fixture is laid out that way in a
# temp dir. fork_tls forks without exec and the child touches TLS for N
# iterations; the parent returns the child's exit status, so rc 0 means the
# child completed every iteration and waitpid reported status 0.
#
# Exit 0 on PASS, 1 on CRASH, 2 when the smoke could not run (setup error).
# Override: MACAPK_BIN_DIR (dir holding macapk-elfexec-legacy + the shim),
# FORK_N (iterations, default 10000), FORK_TIMEOUT (seconds, default 120).
set -u
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HERE/../../../.." && pwd)"
N="${FORK_N:-10000}"
LIMIT="${FORK_TIMEOUT:-120}"
FIXTURE="$HERE/build/fork_tls"

BIN_DIR="${MACAPK_BIN_DIR:-}"
if [ -z "$BIN_DIR" ]; then
  for d in "$REPO/build/dist/Droidmac.app/Contents/bin" /Applications/Droidmac.app/Contents/bin; do
    if [ -x "$d/macapk-elfexec-legacy" ] && [ -f "$d/libmacapk-bionic-shim.dylib" ]; then
      BIN_DIR="$d"
      break
    fi
  done
fi
if [ -z "$BIN_DIR" ] || [ ! -x "$BIN_DIR/macapk-elfexec-legacy" ]; then
  echo "SETUP: macapk-elfexec-legacy not found (set MACAPK_BIN_DIR)" >&2
  exit 2
fi
if [ ! -x "$FIXTURE" ]; then
  bash "$HERE/build_fixture.sh" >&2 || {
    echo "SETUP: fixture build failed" >&2
    exit 2
  }
fi

export DYLD_FALLBACK_LIBRARY_PATH="$REPO/thirdparty/angle-prebuilt/lib"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/.macapk-elfexec"
cp "$BIN_DIR/macapk-elfexec-legacy" "$TMP/macapk-elfexec-legacy"
cp "$FIXTURE" "$TMP/.macapk-elfexec/macapk-elfexec-legacy"

echo "host: $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "binary: $BIN_DIR/macapk-elfexec-legacy"
vtool -show-build "$TMP/macapk-elfexec-legacy" | grep -E "platform|minos|sdk" | tr -s ' \t' ' ' | tr '\n' ';'
echo
echo "iterations: $N"

MACAPK_ELFEXEC_SHIM_DIR="$BIN_DIR" "$TMP/macapk-elfexec-legacy" "$N" >"$TMP/out" 2>"$TMP/err" &
pid=$!
(
  sleep "$LIMIT"
  kill -9 "$pid" 2>/dev/null
) &
wd=$!
wait "$pid"
rc=$?
kill "$wd" 2>/dev/null
wait "$wd" 2>/dev/null

echo "--- stdout ---"
cat "$TMP/out"
echo "--- stderr ---"
cat "$TMP/err"
echo "--- end (rc=$rc) ---"

fail=0
if [ "$rc" -ne 0 ]; then
  if [ "$rc" -gt 128 ]; then
    echo "CRASH: process killed by signal $((rc - 128)) (rc=$rc)"
  else
    echo "CRASH: fixture exit $rc (10 close/errno, 11 TLS counter lost, 12 thread identity, 3/4 fork/waitpid)"
  fi
  fail=1
fi
if ! grep -Eq '^\[x18\] guest fork child' "$TMP/err"; then
  echo "CRASH: no '[x18] guest fork child' line in stderr"
  fail=1
fi
if [ "$fail" -eq 0 ]; then
  echo "PASS: child completed $N iterations, waitpid status 0, fork-child log present"
  exit 0
fi
exit 1
