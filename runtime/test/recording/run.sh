#!/bin/bash
# P4-RECORDING host gate: a 5 s synthetic recording written through the real
# Writer plays back with >= 1 fps x duration H.264 frames; the menu shortcut is
# unique; the recorder uses no screen-capture API (so no TCC prompt).
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../src"

python3 -I "$here/../screenshot/shortcuts.py" "$src/cocoa_bridge.mm"
if ! grep -q 'Start Recording' "$src/cocoa_bridge.mm"; then
  echo "Start Recording menu item not found"
  exit 1
fi

for f in "$src/screen_recorder.mm" "$here/../../include/macapk/screen_recorder.h"; do
  if grep -n -E 'CGWindowList|SCStream|SCShareableContent|ScreenCaptureKit|CGDisplayStream|screencapture' "$f"; then
    echo "FAIL: $f uses a screen-capture API (would trigger the Screen Recording prompt)"
    exit 1
  fi
done

mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/rec.XXXX)"
clang++ -std=c++17 -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
  -I"$here/../../include" \
  -framework Foundation -framework AVFoundation -framework CoreMedia \
  -framework CoreVideo -framework CoreGraphics -framework ImageIO \
  -framework CoreFoundation \
  -o "$out/record" "$here/record.mm" "$src/screen_recorder.mm"
"$out/record" "$out"
if command -v ffprobe >/dev/null 2>&1; then
  mov="$(ls "$out"/Droidmac-*.mov | head -1)"
  ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,nb_frames \
    -of default=nw=1 "$mov"
fi
