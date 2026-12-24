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
# Fallback checks (P2-FORK-FALLBACK): FORK_EXPECT=refuse expects fork() to fail
# with EAGAIN plus the "[x18] guest fork refused" line instead of a child;
# FORK_MODE=clone0 drives the ptrace-emulation clone(0) branch, clone17 the
# clone(SIGCHLD) fork shape (MACAPK_CLONE_FORK); FORK_VARIANT=modern
# runs macapk-elfexec; MACAPK_SHIM_DIR points the elfexec at a freshly built shim
# (default: MACAPK_BIN_DIR); FORK_REFUSE_PATH=ptrace-emu expects that suffix.
set -u
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HERE/../../../.." && pwd)"
N="${FORK_N:-10000}"
LIMIT="${FORK_TIMEOUT:-120}"
FIXTURE="$HERE/build/fork_tls"
EXPECT="${FORK_EXPECT:-pass}"
MODE="${FORK_MODE:-fork}"
VARIANT="${FORK_VARIANT:-legacy}"
case "$VARIANT" in
  legacy) ELFEXEC=macapk-elfexec-legacy ;;
  modern) ELFEXEC=macapk-elfexec ;;
  *) echo "SETUP: FORK_VARIANT must be legacy or modern" >&2; exit 2 ;;
esac

BIN_DIR="${MACAPK_BIN_DIR:-}"
if [ -z "$BIN_DIR" ]; then
  for d in "$REPO/build/dist/Droidmac.app/Contents/bin" /Applications/Droidmac.app/Contents/bin; do
    if [ -x "$d/$ELFEXEC" ] && [ -f "$d/libmacapk-bionic-shim.dylib" ]; then
      BIN_DIR="$d"
      break
    fi
  done
fi
if [ -z "$BIN_DIR" ] || [ ! -x "$BIN_DIR/$ELFEXEC" ]; then
  echo "SETUP: $ELFEXEC not found (set MACAPK_BIN_DIR)" >&2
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
cp "$BIN_DIR/$ELFEXEC" "$TMP/$ELFEXEC"
cp "$FIXTURE" "$TMP/.macapk-elfexec/$ELFEXEC"

echo "host: $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "binary: $BIN_DIR/$ELFEXEC"
vtool -show-build "$TMP/$ELFEXEC" | grep -E "platform|minos|sdk" | tr -s ' \t' ' ' | tr '\n' ';'
echo
echo "iterations: $N"

ARGS=("$N")
case "$MODE" in clone0|clone17) ARGS=("$MODE") ;; esac
MACAPK_ELFEXEC_SHIM_DIR="${MACAPK_SHIM_DIR:-$BIN_DIR}" "$TMP/$ELFEXEC" "${ARGS[@]}" >"$TMP/out" 2>"$TMP/err" &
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
if [ "$EXPECT" = refuse ]; then
  SUFFIX=""
  [ -n "${FORK_REFUSE_PATH:-}" ] && SUFFIX=" path=$FORK_REFUSE_PATH"
  if [ "$rc" -ne 5 ]; then
    echo "FAIL: expected fork refusal (fixture exit 5, EAGAIN), got rc=$rc"
    fail=1
  fi
  if ! grep -Eq "^\[x18\] guest fork refused on legacy variant \(fork child would lose x18\) pid=[0-9]+$SUFFIX\$" "$TMP/err"; then
    echo "FAIL: no refusal line${SUFFIX:+ with$SUFFIX} in stderr"
    fail=1
  fi
  if grep -Eq '^(\[x18\] guest fork child|CHILD-RAN-GUEST-CODE)' "$TMP/err"; then
    echo "FAIL: a child ran guest code"
    fail=1
  fi
  if [ "$fail" -eq 0 ]; then
    echo "PASS: fork refused (-1/EAGAIN), refusal line present, no child, no signal"
    exit 0
  fi
  exit 1
fi
if [ "$rc" -ne 0 ]; then
  if [ "$rc" -gt 128 ]; then
    echo "CRASH: process killed by signal $((rc - 128)) (rc=$rc)"
  else
    echo "CRASH: fixture exit $rc (10 close/errno, 11 TLS counter lost, 12 thread identity, 3/4 fork/waitpid)"
  fi
  fail=1
fi
if [ "$VARIANT" = legacy ] && ! grep -Eq '^\[x18\] guest fork child' "$TMP/err"; then
  echo "CRASH: no '[x18] guest fork child' line in stderr"
  fail=1
fi
if [ "$fail" -eq 0 ]; then
  echo "PASS: child completed $N iterations, waitpid status 0, fork-child log present"
  exit 0
fi
exit 1
