#!/bin/bash
# P4-PRESENT-PATHS host gate: frame_stats.h counter maths plus hook-site source checks.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../src"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/framestats.XXXX)"
fail=0
ok() { echo "PASS $1"; }
bad() {
  echo "FAIL $1"
  fail=1
}

clang++ -std=c++17 -Wall -Wextra -Werror -pthread -I"$src" -o "$out/h" "$here/harness.cpp" || {
  echo "FAIL build"
  exit 1
}
"$out/h" || fail=1

expect() {
  if grep -qF -- "$2" "$1"; then ok "$3"; else bad "$3"; fi
}
expect "$src/angle_glue.cpp" 'macapk::frame_stats::Note(macapk::frame_stats::Source::Gles);' "GLES hook in AngleEndFrame"
expect "$src/skia_metal_bridge.mm" 'Java_com_macapk_graphics_NativeSkiaMetal_notePresent' "Skia JNI hook"
expect "$here/../../java/com/macapk/graphics/MacApkSkia.java" 'NativeSkiaMetal.notePresent();' "Skia readback calls the hook"
expect "$src/angle_glue.cpp" 'void macapk_frame_stats_note(int source)' "exported entry for cross-image paths"

expect "$src/cocoa_bridge.mm" 'macapk::frame_stats::NoteVulkanAcquire((__bridge const void*)self, (__bridge const void*)g_unity_layer, angle_layer);' "Vulkan hook in the nextDrawable swizzle"
expect "$src/cocoa_bridge.mm" 'angle_layer = macapk::AngleBoundLayer();' "Vulkan hook excludes the ANGLE-bound layer"

# The hook must sit immediately before the swap so a withheld tick is not counted.
if awk '/frame_stats::Note\(macapk::frame_stats::Source::Gles\)/{getline n; if (n ~ /eglSwapBuffers\(g_display, g_surface\)/) f=1} END{exit !f}' "$src/angle_glue.cpp"; then
  ok "GLES hook directly precedes eglSwapBuffers"
else
  bad "GLES hook directly precedes eglSwapBuffers"
fi
exit $fail
