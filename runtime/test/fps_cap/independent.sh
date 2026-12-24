#!/bin/bash
# Independent P4-FPS-HUD-CAP host test: compiles and runs independent.cpp, then
# source-checks the View menu wiring and shortcut uniqueness.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../src/cocoa_bridge.mm"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/fpsind.XXXX)"
fail=0
clang++ -std=c++17 -Wall -Wextra -Werror -I"$here/../../include" -o "$out/t" "$here/independent.cpp" 2>"$out/build.log" || {
  tail -n 20 "$out/build.log"
  echo "FAIL build"
  exit 1
}
"$out/t" || fail=1
chk() { if [ "$2" = "1" ]; then echo "PASS $1"; else
  echo "FAIL $1"
  fail=1
fi; }
has() { grep -qF -- "$1" "$src" && echo 1 || echo 0; }
chk "menu: Frame Rate Limit" "$(has '@"Frame Rate Limit"')"
chk "menu: FPS HUD" "$(has '@"FPS HUD"')"
n=$(grep -c 'keyEquivalent:@"f"' "$src")
chk "shortcut f unique among keyEquivalents" "$([ "$n" = 1 ] && echo 1 || echo 0)"
chk "shortcut uses Cmd+Opt" "$(grep -A1 'keyEquivalent:@"f"' "$src" | grep -q 'NSEventModifierFlagCommand | NSEventModifierFlagOption' && echo 1 || echo 0)"
exit $fail
