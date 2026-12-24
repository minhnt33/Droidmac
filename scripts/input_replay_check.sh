#!/usr/bin/env bash
# P3-REPLAY-ASSERT: replay joystick + aim + fire in every press/release order
# through the inject file and assert the DROIDMAC_TRACE_TOUCH output.
#
# Replay scripts use ONLY hostkeydown / hostkeyup (they pass through the key
# bindings; the `key` verb bypasses them, TouchDispatcher.macapkInjectRoute)
# plus mouserel / magnify / pad.
#
# Usage:
#   scripts/input_replay_check.sh check <trace> [--gestures N] [--pinch] [--no-double-delivery]
#   scripts/input_replay_check.sh gen <outdir>     write every replay script + expected.txt
#   scripts/input_replay_check.sh selftest         fixtures: good trace exits 0, injected second DOWN exits 1
#   scripts/input_replay_check.sh live             windowed run (needs DROIDMAC_REPLAY_LAUNCH)
#
# Trace format (VirtualTouchArbiter.formatTrace):
#   [touch] t=<ms> act=<DOWN|UP|MOVE|POINTER_DOWN|POINTER_UP>(<idx>) n=<count> p=<id>:<x>,<y>;...
# UP / POINTER_UP frames still list the lifted pointer.
#
# Assertions (check): per pointer exactly one DOWN and one UP per gesture; no
# second DOWN while a pointer is held; every MOVE carries all active pointers;
# nothing left held at the end; --gestures N expects exactly N complete
# gestures; --pinch expects a frame with >=3 pointers (joystick still held
# during a two-finger pinch); --no-double-delivery rejects two held pointers
# at identical coordinates (one input delivered by two routes).
#
# Live run: DROIDMAC_REPLAY_LAUNCH is a shell command that starts the app
# windowed on a profile binding the keys below. The script exports
# MACAPK_INJECT_FILE and DROIDMAC_TRACE_TOUCH=1 for it and reads the launched
# command's stderr as the trace. It never builds, signs or promotes anything.
#   DROIDMAC_REPLAY_JOY_KEY   joystick key code           (default 51, KEYCODE_W)
#   DROIDMAC_REPLAY_FIRE_KEY  fire key code               (default 62, KEYCODE_SPACE)
#   DROIDMAC_REPLAY_AIM_FREE_KEY  key that frees capture  (default 111, KEYCODE_ESCAPE)
#   DROIDMAC_REPLAY_PAD=1     also replay a `pad` section (needs a profile with a gamepad mapping)
#   DROIDMAC_REPLAY_MACRO_KEY / _MACRO_LOOPS / _MACRO_GESTURES_PER_LOOP
#                             replay a stored macro bound to that key
#   DROIDMAC_REPLAY_SECONDS   max run time               (default 240)
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
FIX="$HERE/input-replay"

JOY=${DROIDMAC_REPLAY_JOY_KEY:-51}
FIRE=${DROIDMAC_REPLAY_FIRE_KEY:-62}
FREE=${DROIDMAC_REPLAY_AIM_FREE_KEY:-111}

die() {
  echo "input_replay_check: $*" >&2
  exit 2
}

check_trace() {
  local trace=$1
  shift
  local want=-1 pinch=0 nodouble=0
  while [ $# -gt 0 ]; do
    case $1 in
    --gestures)
      [ $# -ge 2 ] || die "--gestures needs N"
      want=$2
      shift
      ;;
    --pinch) pinch=1 ;;
    --no-double-delivery) nodouble=1 ;;
    *) die "unknown option $1" ;;
    esac
    shift
  done
  [ -r "$trace" ] || die "cannot read trace $trace"
  awk -v want="$want" -v pinch="$pinch" -v nodouble="$nodouble" '
    function fail(msg) { print "FAIL line " NR ": " msg " :: " $0; bad++ }
    function held(id) { return (id in px) }
    BEGIN { bad = 0; downs = 0; ups = 0; frames = 0; maxn = 0; cnt = 0 }
    /^\[touch\] / {
        if (!match($0, /act=[A-Z_]+\([0-9]+\)/)) { fail("unparseable act"); next }
        a = substr($0, RSTART + 4, RLENGTH - 4)
        split(a, ap, /[()]/); act = ap[1]; idx = ap[2] + 0
        if (!match($0, / n=[0-9]+ p=/)) { fail("unparseable n/p"); next }
        n = substr($0, RSTART + 3, RLENGTH - 6) + 0
        body = substr($0, RSTART + RLENGTH)
        m = (body == "") ? 0 : split(body, parts, ";")
        if (m != n) { fail("n=" n " but " m " pointers listed"); next }
        delete fid; delete fx; delete fy
        for (i = 0; i < m; i++) {
            split(parts[i + 1], q, /[:,]/)
            if (q[1] == "" || q[2] == "" || q[3] == "") { fail("bad pointer field"); next }
            fid[i] = q[1]; fx[i] = q[2]; fy[i] = q[3]
        }
        frames++; if (n > maxn) maxn = n
        if (idx >= n) { fail("action index " idx " >= n=" n); next }
        if (act == "DOWN") {
            if (cnt != 0) fail("second DOWN while " cnt " pointer(s) held")
            else if (n != 1) fail("DOWN must carry exactly one pointer")
            if (held(fid[0])) fail("DOWN for pointer " fid[0] " already held")
            downs++; px[fid[0]] = fx[0]; py[fid[0]] = fy[0]; cnt = length(px)
        } else if (act == "POINTER_DOWN") {
            if (cnt == 0) fail("POINTER_DOWN with nothing held")
            if (n != cnt + 1) fail("POINTER_DOWN n=" n " expected " (cnt + 1))
            if (held(fid[idx])) fail("POINTER_DOWN for pointer " fid[idx] " already held (duplicate DOWN)")
            downs++
            delete px; delete py
            for (i = 0; i < m; i++) { px[fid[i]] = fx[i]; py[fid[i]] = fy[i] }
            cnt = length(px)
        } else if (act == "UP" || act == "POINTER_UP") {
            if (act == "UP" && n != 1) fail("UP must carry exactly one pointer")
            if (act == "POINTER_UP" && n < 2) fail("POINTER_UP needs >= 2 pointers")
            if (n != cnt) fail(act " carries " n " pointers, " cnt " held")
            if (!held(fid[idx])) fail(act " for pointer " fid[idx] " that is not held (duplicate UP)")
            else { delete px[fid[idx]]; delete py[fid[idx]]; ups++ }
            cnt = length(px)
        } else if (act == "MOVE") {
            if (n != cnt) fail("MOVE carries " n " pointers, " cnt " active")
            else for (i = 0; i < m; i++) {
                if (!held(fid[i])) fail("MOVE carries pointer " fid[i] " that is not held")
                else { px[fid[i]] = fx[i]; py[fid[i]] = fy[i] }
            }
        } else { fail("unknown action " act); next }
        if (nodouble && act != "UP" && act != "POINTER_UP") {
            for (a1 in px) for (b1 in px) if (a1 < b1 && px[a1] == px[b1] && py[a1] == py[b1])
                fail("pointers " a1 " and " b1 " both at " px[a1] "," py[a1] " (double delivery)")
        }
    }
    END {
        if (frames == 0) { print "FAIL: no [touch] lines in trace"; exit 1 }
        if (cnt != 0) { print "FAIL: " cnt " pointer(s) still held at end of trace"; bad++ }
        if (downs != ups) { print "FAIL: " downs " DOWN vs " ups " UP"; bad++ }
        if (want >= 0 && downs != want) { print "FAIL: expected " want " gestures, saw " downs; bad++ }
        if (pinch && maxn < 3) { print "FAIL: no >=3-pointer frame (pinch during held joystick), max n=" maxn; bad++ }
        if (bad) { print "input_replay_check: " bad " violation(s)"; exit 1 }
        print "input_replay_check: OK frames=" frames " gestures=" downs " max_pointers=" maxn
    }' "$trace"
}

emit_press() {
  case $1 in
  J) echo "hostkeydown $JOY" ;;
  A)
    echo "mouserel 12 -7"
    echo "mouserel 6 4"
    ;;
  F) echo "hostkeydown $FIRE" ;;
  esac
}
emit_release() {
  case $1 in
  J) echo "hostkeyup $JOY" ;;
  A)
    echo "hostkeydown $FREE"
    echo "hostkeyup $FREE"
    ;;
  F) echo "hostkeyup $FIRE" ;;
  esac
}

PERMS="J,A,F J,F,A A,J,F A,F,J F,J,A F,A,J"

# One script per (press order x release order): 36, 3 gestures each.
gen_orders() {
  local out=$1 np nr c
  for np in $PERMS; do
    for nr in $PERMS; do
      f="$out/order_${np//,/}_${nr//,/}.txt"
      {
        echo "# press ${np//,/ } / release ${nr//,/ } (J joystick, A aim, F fire)"
        for c in ${np//,/ }; do
          emit_press "$c"
          echo "sleep 120"
        done
        for c in ${nr//,/ }; do
          emit_release "$c"
          echo "sleep 120"
        done
      } >"$f"
    done
  done
}

gen_pinch() {
  {
    echo "# trackpad pinch while the joystick is held"
    emit_press J
    echo "sleep 120"
    echo "magnify 0.5 0.5 0 0"
    echo "sleep 60"
    echo "magnify 0.5 0.5 1 0.25"
    echo "sleep 60"
    echo "magnify 0.5 0.5 1 0.25"
    echo "sleep 60"
    echo "magnify 0.5 0.5 2 0"
    echo "sleep 120"
    emit_release J
    echo "sleep 120"
  } >"$1/pinch_during_joy.txt"
}

gen_all() {
  local out=$1
  mkdir -p "$out" || die "cannot create $out"
  gen_orders "$out"
  gen_pinch "$out"
  local gestures=$((36 * 3 + 3))
  if [ -n "${DROIDMAC_REPLAY_MACRO_KEY:-}" ]; then
    local loops=${DROIDMAC_REPLAY_MACRO_LOOPS:-3} per=${DROIDMAC_REPLAY_MACRO_GESTURES_PER_LOOP:-1}
    {
      echo "# stored macro bound to key ${DROIDMAC_REPLAY_MACRO_KEY}, loops=$loops"
      echo "hostkeydown $DROIDMAC_REPLAY_MACRO_KEY"
      echo "hostkeyup $DROIDMAC_REPLAY_MACRO_KEY"
      echo "sleep 4000"
    } >"$out/macro.txt"
    gestures=$((gestures + loops * per))
  fi
  if [ "${DROIDMAC_REPLAY_PAD:-0}" = 1 ]; then
    cp "$FIX/pad_mapped.txt" "$out/pad_mapped.txt" || die "missing $FIX/pad_mapped.txt"
    gestures=$((gestures + 1))
  fi
  echo "$gestures" >"$out/expected_gestures.txt"
}

selftest() {
  local rc=0 d
  d=$(mktemp -d /tmp/w13t/replay.XXXXXX 2>/dev/null || mktemp -d "${TMPDIR:-/tmp}/replay.XXXXXX") || die "mktemp"
  echo "== good trace: expect exit 0"
  check_trace "$FIX/trace_good.txt" --gestures 3 --pinch --no-double-delivery || rc=1
  echo "== good macro trace (3 loops): expect exit 0"
  check_trace "$FIX/trace_macro_3loops.txt" --gestures 3 || rc=1
  echo "== good mapped-gamepad trace: expect exit 0"
  check_trace "$FIX/trace_pad_good.txt" --gestures 1 --no-double-delivery || rc=1
  local bad
  for bad in trace_bad_second_down trace_bad_move_missing_pointer trace_bad_duplicate_up trace_bad_pad_double; do
    echo "== $bad: expect exit 1"
    if check_trace "$FIX/$bad.txt" --no-double-delivery; then
      echo "FAIL: $bad accepted"
      rc=1
    fi
  done
  echo "== wrong gesture count: expect exit 1"
  if check_trace "$FIX/trace_good.txt" --gestures 4; then
    echo "FAIL: wrong count accepted"
    rc=1
  fi
  gen_all "$d/gen" && for f in "$d"/gen/order_*.txt; do
    grep -qE '^key( |$)' "$f" && {
      echo "FAIL: $f uses the key verb"
      rc=1
    }
  done
  [ "$(ls "$d"/gen/order_*.txt | wc -l | tr -d ' ')" = 36 ] || {
    echo "FAIL: expected 36 order scripts"
    rc=1
  }
  [ $rc = 0 ] && echo "selftest: PASS" || echo "selftest: FAIL"
  return $rc
}

live() {
  [ -n "${DROIDMAC_REPLAY_LAUNCH:-}" ] || {
    echo "NEEDS YOU: set DROIDMAC_REPLAY_LAUNCH to a command that starts the app windowed on a profile" >&2
    echo "  binding joystick=$JOY fire=$FIRE with aim capture freed by $FREE, e.g. a dev launch of an APK." >&2
    echo "  It must honour MACAPK_INJECT_FILE and print DROIDMAC_TRACE_TOUCH lines to stderr." >&2
    exit 3
  }
  local d
  d=$(mktemp -d /tmp/w13t/replay-live.XXXXXX 2>/dev/null || mktemp -d "${TMPDIR:-/tmp}/replay-live.XXXXXX") || die "mktemp"
  gen_all "$d/gen"
  local inject="$d/inject.txt" trace="$d/trace.txt" f
  : >"$inject"
  export MACAPK_INJECT_FILE="$inject" DROIDMAC_TRACE_TOUCH=1
  bash -c "$DROIDMAC_REPLAY_LAUNCH" >"$d/stdout.txt" 2>"$d/stderr.txt" &
  local pid=$!
  # The driver consumes the file (rename + delete) and replays once an activity
  # exists, so feed it one script at a time and wait for it to drain.
  sleep "${DROIDMAC_REPLAY_BOOT_SECONDS:-20}"
  local deadline=$(($(date +%s) + ${DROIDMAC_REPLAY_SECONDS:-240}))
  for f in "$d"/gen/*.txt; do
    case $f in */expected_gestures.txt) continue ;; esac
    [ "$(date +%s)" -lt "$deadline" ] || {
      echo "input_replay_check: time budget hit before $f" >&2
      break
    }
    cat "$f" >>"$inject"
    local spins=0
    while [ -s "$inject" ] && [ $spins -lt 100 ]; do
      sleep 0.3
      spins=$((spins + 1))
    done
    sleep 0.5
  done
  sleep 1
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  grep '^\[touch\]' "$d/stderr.txt" >"$trace"
  echo "live trace: $trace ($(wc -l <"$trace" | tr -d ' ') frames); logs in $d"
  local expect
  expect=$(<"$d/gen/expected_gestures.txt")
  check_trace "$trace" --gestures "$expect" --no-double-delivery
}

cmd=${1:-}
[ $# -gt 0 ] && shift
case $cmd in
check)
  [ $# -ge 1 ] || die "check needs a trace file"
  check_trace "$@"
  ;;
gen)
  [ $# -eq 1 ] || die "gen needs an output dir"
  gen_all "$1" && echo "wrote scripts to $1 (expected gestures: $(<"$1/expected_gestures.txt"))"
  ;;
selftest) selftest ;;
live) live ;;
*)
  sed -n '2,37p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
  ;;
esac
