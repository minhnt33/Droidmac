#!/bin/bash
# P4-FPS-HUD-CAP host gate: pacing at each cap on a simulated 120 Hz panel, HUD text,
# shortcut uniqueness, and the wiring into cocoa_bridge.mm.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../src"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/fpscap.XXXX)"
fail=0
ok() { echo "PASS $1"; }
bad() {
  echo "FAIL $1"
  fail=1
}

clang++ -std=c++17 -Wall -Wextra -Werror -I"$here/../../include" -o "$out/h" "$here/harness.cpp" 2>"$out/build.log" || {
  cat "$out/build.log"
  echo "FAIL build"
  exit 1
}
"$out/h" 2>/dev/null || fail=1

python3 -I "$here/../screenshot/shortcuts.py" "$src/cocoa_bridge.mm" || bad "shortcut uniqueness"

expect() {
  if grep -qF -- "$2" "$1"; then ok "$3"; else bad "$3"; fi
}
expect "$src/cocoa_bridge.mm" 'return fpscap::CeilingFor(g_user_fps_cap.load(std::memory_order_relaxed), v);' "cap feeds the single rate clamp"
expect "$src/cocoa_bridge.mm" 'install_fps_cap_menu(mainMenu);' "cap menu installed"
expect "$src/cocoa_bridge.mm" '@selector(macapkSetFpsCap:)' "cap items wired"
expect "$src/cocoa_bridge.mm" '@selector(macapkToggleFpsHud:)' "HUD item wired"
exit $fail
