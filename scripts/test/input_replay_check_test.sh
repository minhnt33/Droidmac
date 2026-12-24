#!/usr/bin/env bash
# Contract test for P3-REPLAY-ASSERT (scripts/input_replay_check.sh).
# Builds its own traces (format: VirtualTouchArbiter.formatTrace) and asserts
# exit codes of the public CLI: `check <trace> [flags]` and `gen <outdir>`.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$HERE/../input_replay_check.sh"
mkdir -p /tmp/w13t
W="$(mktemp -d /tmp/w13t/rt.XXXX)"
trap 'rm -rf "$W"' EXIT

PASS=0
FAIL=0
t=100

# line <act> <idx> <pointers...>   pointers are "id:x,y"
line() {
  local act="$1" idx="$2"
  shift 2
  local n=$# p="" first=1 x
  for x in "$@"; do
    if [ "$first" = 1 ]; then
      p="$x"
      first=0
    else p="$p;$x"; fi
  done
  t=$((t + 16))
  echo "[touch] t=$t act=$act($idx) n=$n p=$p"
}

# expect_rc <name> <expected-rc> <cmd...>
expect_rc() {
  local name="$1" want="$2"
  shift 2
  local rc=0
  "$@" >"$W/out.log" 2>&1 || rc=$?
  if [ "$rc" = "$want" ]; then
    PASS=$((PASS + 1))
    echo "ok   - $name"
  else
    FAIL=$((FAIL + 1))
    echo "FAIL - $name (want rc=$want got rc=$rc)"
  fi
}

good_gesture() {
  line DOWN 0 "0:100.0,200.0"
  line MOVE 0 "0:110.0,205.0"
  line UP 0 "0:110.0,205.0"
}

# 1. good single gesture
good_gesture >"$W/good.txt"
expect_rc "1 good single gesture exits 0" 0 bash "$CHECK" check "$W/good.txt"

# 2. injected second DOWN while pointer held
{
  line DOWN 0 "0:100.0,200.0"
  line DOWN 0 "0:100.0,200.0"
  line UP 0 "0:100.0,200.0"
} >"$W/dd.txt"
expect_rc "2 injected second DOWN exits 1" 1 bash "$CHECK" check "$W/dd.txt"

# 3. duplicate UP
{
  line DOWN 0 "0:100.0,200.0"
  line UP 0 "0:100.0,200.0"
  line UP 0 "0:100.0,200.0"
} >"$W/du.txt"
expect_rc "3 duplicate UP exits 1" 1 bash "$CHECK" check "$W/du.txt"

# 4. MOVE missing an active pointer
{
  line DOWN 0 "0:100.0,200.0"
  line POINTER_DOWN 1 "0:100.0,200.0" "1:500.0,300.0"
  line MOVE 0 "0:101.0,201.0"
  line POINTER_UP 1 "0:101.0,201.0" "1:500.0,300.0"
  line UP 0 "0:101.0,201.0"
} >"$W/mm.txt"
expect_rc "4 MOVE missing an active pointer exits 1" 1 bash "$CHECK" check "$W/mm.txt"

# 4b. control for 4: same shape, MOVE carries both pointers
{
  line DOWN 0 "0:100.0,200.0"
  line POINTER_DOWN 1 "0:100.0,200.0" "1:500.0,300.0"
  line MOVE 0 "0:101.0,201.0" "1:501.0,301.0"
  line POINTER_UP 1 "0:101.0,201.0" "1:501.0,301.0"
  line UP 0 "0:101.0,201.0"
} >"$W/mok.txt"
expect_rc "4b MOVE carrying all pointers exits 0" 0 bash "$CHECK" check "$W/mok.txt"

# 5. pointer left held at end
{
  line DOWN 0 "0:100.0,200.0"
  line MOVE 0 "0:101.0,201.0"
} >"$W/held.txt"
expect_rc "5 pointer left held at end exits 1" 1 bash "$CHECK" check "$W/held.txt"

# 6. --gestures N
{
  good_gesture
  good_gesture
} >"$W/two.txt"
expect_rc "6a --gestures 2 on two gestures exits 0" 0 bash "$CHECK" check "$W/two.txt" --gestures 2
expect_rc "6b --gestures 1 on two gestures exits 1" 1 bash "$CHECK" check "$W/two.txt" --gestures 1
expect_rc "6c --gestures 3 on two gestures exits 1" 1 bash "$CHECK" check "$W/two.txt" --gestures 3

# 7. --pinch
{
  line DOWN 0 "0:100.0,200.0"
  line POINTER_DOWN 1 "0:100.0,200.0" "1:400.0,300.0"
  line POINTER_DOWN 2 "0:100.0,200.0" "1:400.0,300.0" "2:600.0,300.0"
  line MOVE 0 "0:100.0,200.0" "1:390.0,300.0" "2:610.0,300.0"
  line POINTER_UP 2 "0:100.0,200.0" "1:390.0,300.0" "2:610.0,300.0"
  line POINTER_UP 1 "0:100.0,200.0" "1:390.0,300.0"
  line UP 0 "0:100.0,200.0"
} >"$W/pinch.txt"
expect_rc "7a --pinch with a 3-pointer frame exits 0" 0 bash "$CHECK" check "$W/pinch.txt" --pinch
expect_rc "7b --pinch without a 3-pointer frame exits 1" 1 bash "$CHECK" check "$W/mok.txt" --pinch

# 8. --no-double-delivery
{
  line DOWN 0 "0:300.0,300.0"
  line POINTER_DOWN 1 "0:300.0,300.0" "1:300.0,300.0"
  line POINTER_UP 1 "0:300.0,300.0" "1:300.0,300.0"
  line UP 0 "0:300.0,300.0"
} >"$W/dbl.txt"
expect_rc "8a identical coords exits 1 with --no-double-delivery" 1 bash "$CHECK" check "$W/dbl.txt" --no-double-delivery
expect_rc "8b distinct coords exits 0 with --no-double-delivery" 0 bash "$CHECK" check "$W/mok.txt" --no-double-delivery

# 9. gen: no `key` verb, all 3! orders of J/A/F
G="$W/gen"
mkdir -p "$G"
expect_rc "9a gen exits 0" 0 bash "$CHECK" gen "$G"
if grep -rEq '^[[:space:]]*key[[:space:]]' "$G"; then
  FAIL=$((FAIL + 1))
  echo "FAIL - 9b generated scripts contain a key verb"
else
  PASS=$((PASS + 1))
  echo "ok   - 9b generated scripts contain no key verb"
fi
if grep -rEq '^[[:space:]]*hostkeydown[[:space:]]' "$G"; then
  PASS=$((PASS + 1))
  echo "ok   - 9c generated scripts use hostkeydown"
else
  FAIL=$((FAIL + 1))
  echo "FAIL - 9c generated scripts use hostkeydown"
fi
# Each script's header comment reads: "# press X Y Z / release X Y Z ..."
press_orders="$(grep -rhE '^# press [JAF] [JAF] [JAF] /' "$G" | awk '{print $3 $4 $5}' | sort -u)"
n_press="$(printf '%s\n' "$press_orders" | grep -c .)"
valid_perm=1
for o in $press_orders; do
  case "$o" in
  JAF | JFA | AJF | AFJ | FJA | FAJ) ;;
  *) valid_perm=0 ;;
  esac
done
if [ "$n_press" = 6 ] && [ "$valid_perm" = 1 ]; then
  PASS=$((PASS + 1))
  echo "ok   - 9d gen covers all 6 distinct press orders"
else
  FAIL=$((FAIL + 1))
  echo "FAIL - 9d distinct press orders: $n_press (want 6)"
fi
rel_orders="$(grep -rhE '^# press [JAF] [JAF] [JAF] / release [JAF] [JAF] [JAF]' "$G" | awk '{print $7 $8 $9}' | sort -u)"
n_rel="$(printf '%s\n' "$rel_orders" | grep -c .)"
if [ "$n_rel" = 6 ]; then
  PASS=$((PASS + 1))
  echo "ok   - 9e gen covers all 6 distinct release orders"
else
  FAIL=$((FAIL + 1))
  echo "FAIL - 9e distinct release orders: $n_rel (want 6)"
fi

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" = 0 ]
