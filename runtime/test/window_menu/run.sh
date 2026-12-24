#!/bin/bash
# P4-WINDOW-MENU host gate: per-package mute persistence, audio mute seam, level mapping, shortcut uniqueness.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../src"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/winmenu.XXXX)"
fail=0
ok() { echo "PASS $1"; }
bad() {
  echo "FAIL $1"
  fail=1
}

clang++ -std=c++17 -Wall -Wextra -Werror -I"$here/../../include" -o "$out/h" "$here/harness.cpp" || {
  echo "FAIL build"
  exit 1
}
mkdir -p "$out/home"
"$out/h" "$out/home" run || fail=1

python3 -I "$here/../screenshot/shortcuts.py" "$src/cocoa_bridge.mm" || bad "shortcut uniqueness"

expect() {
  if grep -qF -- "$2" "$1"; then ok "$3"; else bad "$3"; fi
}
expect "$src/audio_backend.mm" 'macapk::wprefs::ApplyMute(s->scratch, got,' "render path applies the mute"
expect "$src/audio_backend.mm" 'extern "C" void macapk_audio_set_user_mute(int muted)' "mute export"
expect "$src/cocoa_bridge.mm" 'dlsym(RTLD_DEFAULT, "macapk_audio_set_user_mute")' "menu reaches the export"
expect "$src/cocoa_bridge.mm" 'install_window_menu(mainMenu, appTitle);' "menu installed"
expect "$src/main.cpp" 'setenv("MACAPK_PACKAGE", manifest_pkg.c_str(), 0);' "main.cpp sets MACAPK_PACKAGE from the manifest"
if grep -q 'MACAPK_APP_CACHE_DIR' "$here/../../include/macapk/window_prefs.h" &&
  grep -q 'getenv("MACAPK_APP_CACHE_DIR")' "$here/../../include/macapk/window_prefs.h"; then
  bad "window_prefs.h must not read MACAPK_APP_CACHE_DIR"
else
  ok "window_prefs.h does not read MACAPK_APP_CACHE_DIR"
fi
expect "$src/cocoa_bridge.mm" '[w setLevel:(NSWindowLevel)macapk::wprefs::LevelFor(on)];' "toggle sets NSWindow.level"
exit $fail
