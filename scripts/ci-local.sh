#!/usr/bin/env bash
# P5-CI-LOCAL: run the local CI gate chain, stopping at the first failing step.
#
# Steps, in order: stage0, stage1a, rename_gate, bundle_audit, input_replay, smoke.
# One PASS line per step; on failure prints "FAIL <step>" and exits with that step's
# status (never 0).
#
# usage: scripts/ci-local.sh [--list] [--only STEP[,STEP...]]
#
# Test seam: CI_LOCAL_<STEP> (upper case, e.g. CI_LOCAL_RENAME_GATE) replaces that step's
# command with the given executable path, so a host test can force a failure without
# editing tracked files. The override is executed directly with no arguments.
#
# CI_LOCAL_BUNDLE overrides the bundle audited by bundle_audit (default build/dist/Droidmac.app).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

STEPS="stage0 stage1a rename_gate bundle_audit input_replay smoke"
BUNDLE="${CI_LOCAL_BUNDLE:-build/dist/Droidmac.app}"

export DYLD_FALLBACK_LIBRARY_PATH="$ROOT/thirdparty/angle-prebuilt/lib${DYLD_FALLBACK_LIBRARY_PATH:+:$DYLD_FALLBACK_LIBRARY_PATH}"

step_cmd() {
  case "$1" in
  stage0) echo "bash runtime/translator/test/run_stage0.sh" ;;
  stage1a) echo "bash runtime/translator/test/run_stage1a.sh" ;;
  rename_gate) echo "bash scripts/rename_gate.sh" ;;
  bundle_audit) echo "bash scripts/audit_bundle_deps.sh $BUNDLE" ;;
  input_replay) echo "bash scripts/input_replay_check.sh selftest" ;;
  smoke) echo "bash scripts/smoke.sh" ;;
  *) return 1 ;;
  esac
}

usage() {
  printf 'usage: %s [--list] [--only STEP[,STEP...]]\nsteps: %s\n' "${0##*/}" "$STEPS" >&2
}

selected="$STEPS"
while [ $# -gt 0 ]; do
  case "$1" in
  --list)
    for s in $STEPS; do echo "$s"; done
    exit 0
    ;;
  --only)
    [ $# -ge 2 ] || {
      usage
      exit 2
    }
    selected="${2//,/ }"
    shift 2
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage
    exit 2
    ;;
  esac
done

for s in $selected; do
  step_cmd "$s" >/dev/null || {
    echo "ci-local: unknown step '$s'" >&2
    usage
    exit 2
  }
done

for s in $selected; do
  var="CI_LOCAL_$(printf '%s' "$s" | tr '[:lower:]' '[:upper:]')"
  override="${!var:-}"
  echo "=== ci-local: $s ==="
  if [ -n "$override" ]; then
    "$override"
  else
    read -ra cmd <<<"$(step_cmd "$s")"
    "${cmd[@]}"
  fi
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "FAIL $s (exit $rc)" >&2
    exit "$rc"
  fi
  echo "PASS $s"
done

echo "ci-local: all steps passed"
