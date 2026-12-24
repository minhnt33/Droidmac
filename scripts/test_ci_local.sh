#!/usr/bin/env bash
# Host test for scripts/ci-local.sh: every step is stubbed; a failing rename gate must stop the chain.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p /tmp/w13t
T="$(mktemp -d /tmp/w13t/cil.XXXX)"
trap 'rm -rf "$T"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

bash -n "$ROOT/scripts/ci-local.sh" || fail "bash -n"

mk() { # name exit-code
  printf '#!/bin/sh\necho ran >> "%s/%s.ran"\nexit %s\n' "$T" "$1" "$2" >"$T/$1"
  chmod +x "$T/$1"
}
for s in stage0 stage1a rename_gate bundle_audit input_replay smoke; do mk "$s" 0; done

export CI_LOCAL_STAGE0="$T/stage0" CI_LOCAL_STAGE1A="$T/stage1a" CI_LOCAL_RENAME_GATE="$T/rename_gate"
export CI_LOCAL_BUNDLE_AUDIT="$T/bundle_audit" CI_LOCAL_INPUT_REPLAY="$T/input_replay" CI_LOCAL_SMOKE="$T/smoke"

bash "$ROOT/scripts/ci-local.sh" >"$T/ok.out" 2>&1 || fail "all-pass run exited nonzero"
[ -f "$T/smoke.ran" ] || fail "smoke did not run in all-pass run"
[ "$(grep -c '^PASS ' "$T/ok.out")" -eq 6 ] || fail "expected 6 PASS lines"

rm -f "$T"/*.ran
mk rename_gate 1
bash "$ROOT/scripts/ci-local.sh" >"$T/bad.out" 2>&1
rc=$?
[ "$rc" -ne 0 ] || fail "forced rename gate failure exited 0"
[ -f "$T/stage1a.ran" ] || fail "earlier step did not run"
for later in bundle_audit input_replay smoke; do
  [ ! -f "$T/$later.ran" ] || fail "$later ran after rename_gate failed"
done
grep -q '^FAIL rename_gate' "$T/bad.out" || fail "failing step not reported"

echo "test_ci_local: ok"
