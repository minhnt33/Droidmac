#!/bin/bash
# P4-SCREENSHOT host gate: menu shortcut uniqueness + PNG save/blank-check, no AppKit, no TCC.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
python3 -I "$here/shortcuts.py" "$here/../../src/cocoa_bridge.mm"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/shot.XXXX)"
clang++ -std=c++17 -Wall -Wextra -Werror -I"$here/../../include" \
  -framework CoreFoundation -framework CoreGraphics -framework ImageIO \
  -o "$out/png" "$here/png.cpp"
"$out/png" "$out"
