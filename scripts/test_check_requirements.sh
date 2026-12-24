#!/usr/bin/env bash
# Black-box tests for the platform gate of scripts/check-requirements.sh.
# Shims `uname` and `sw_vers` on PATH; asserts rc==2 for platform failures,
# and rc!=2 plus the platform OK line for passes.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/check-requirements.sh"
REAL_UNAME="$(command -v uname)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cr-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
report() { # name ok detail
  if [[ "$2" == 1 ]]; then
    printf 'PASS: %s\n' "$1"
    PASS=$((PASS + 1))
  else
    printf 'FAIL: %s (%s)\n' "$1" "$3"
    FAIL=$((FAIL + 1))
  fi
}

# run_case <os> <ver> <arch> -> sets RC, OUT
run_case() {
  local d="$TMP/shim.$RANDOM$RANDOM"
  mkdir -p "$d"
  cat >"$d/sw_vers" <<EOF
#!/bin/sh
if [ "\$1" = "-productVersion" ]; then echo "$2"; else echo "ProductVersion: $2"; fi
EOF
  cat >"$d/uname" <<EOF
#!/bin/sh
case "\$1" in
  -s) echo "$1" ;;
  -m) echo "$3" ;;
  *) exec "$REAL_UNAME" "\$@" ;;
esac
EOF
  chmod +x "$d/sw_vers" "$d/uname"
  OUT="$(PATH="$d:$PATH" bash "$SCRIPT" 2>&1 </dev/null)"
  RC=$?
}

expect_fail() { # name os ver arch
  run_case "$2" "$3" "$4"
  [[ $RC -eq 2 ]] && report "$1" 1 "" || report "$1" 0 "expected rc=2, got rc=$RC"
}
expect_pass() { # name ver
  run_case Darwin "$2" arm64
  local ok=1 why=""
  [[ $RC -ne 2 ]] || {
    ok=0
    why="rc=2 (platform rejected)"
  }
  grep -qF "macOS $2 (>= 15.0)" <<<"$OUT" || {
    ok=0
    why="$why; missing OK line 'macOS $2 (>= 15.0)'"
  }
  report "$1" "$ok" "$why"
}

expect_fail "macOS 14.7 fails" Darwin 14.7 arm64
expect_fail "macOS 14.99 fails" Darwin 14.99 arm64
expect_fail "macOS 13.0 fails" Darwin 13.0 arm64
expect_fail "macOS 14.7.1 fails" Darwin 14.7.1 arm64
expect_fail "x86_64 arch fails" Darwin 15.8 x86_64
expect_fail "non-Darwin OS fails" Linux 15.8 arm64
expect_pass "macOS 15.0 passes (boundary)" 15.0
expect_pass "macOS 15.8 passes" 15.8
expect_pass "macOS 15.10 passes (numeric cmp)" 15.10
expect_pass "macOS 26.4 passes" 26.4
expect_pass "macOS 16 (no minor) passes" 16

# Real host
HOST_OUT="$(bash "$SCRIPT" 2>&1 </dev/null)"
HOST_RC=$?
HV="$(sw_vers -productVersion)"
[[ $HOST_RC -eq 0 ]] && report "host rc==0" 1 "" || report "host rc==0" 0 "rc=$HOST_RC"
grep -qF "macOS $HV (>= 15.0)" <<<"$HOST_OUT" &&
  report "host shows platform OK line" 1 "" ||
  report "host shows platform OK line" 0 "no 'macOS $HV (>= 15.0)'"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
