#!/usr/bin/env bash
# Independent host gate for P4-PRESENT-PATHS: contract tests + source/doc citation checks.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
src="$root/runtime/src"
doc="$root/docs/present-paths.md"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/fs-indep.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

[ -f "$src/frame_stats.h" ] || {
  echo "FAIL: $src/frame_stats.h missing"
  exit 1
}

# The C export lives in angle_glue.cpp (which needs ANGLE to build); lift just that
# function (attribute line through closing brace) so the real text is what gets tested.
{
  echo '#include "frame_stats.h"'
  awk '/^extern "C" __attribute__\(\(used/{p=1} p{print} p&&/^}/{exit}' "$src/angle_glue.cpp"
} >"$tmp/export.cpp"
grep -q 'macapk_frame_stats_note' "$tmp/export.cpp" || {
  echo "FAIL: export not found in angle_glue.cpp"
  exit 1
}

clang++ -std=c++17 -Wall -Wextra -Werror -pthread -I "$src" \
  "$here/independent.cpp" "$tmp/export.cpp" -o "$tmp/indep"
"$tmp/indep"

fail=0
need() { # file pattern label
  if grep -qF -- "$2" "$1"; then echo "ok   $3"; else
    echo "FAIL $3"
    fail=1
  fi
}
need "$src/angle_glue.cpp" 'frame_stats::Note(macapk::frame_stats::Source::Gles)' "GLES call site"
need "$src/cocoa_bridge.mm" 'frame_stats::NoteVulkanAcquire(' "Vulkan call site"
need "$src/skia_metal_bridge.mm" 'macapk_frame_stats_note' "Skia bridge call site"
need "$root/runtime/java/com/macapk/graphics/MacApkSkia.java" 'NativeSkiaMetal.notePresent()' "Skia GpuTarget.read call site"
for f in angle_glue.cpp cocoa_bridge.mm skia_metal_bridge.mm MacApkSkia.java frame_stats.h; do
  need "$doc" "$f" "doc names $f"
done
need "$doc" 'macapk_bounded_nextDrawable' "doc names Vulkan acquire symbol"
need "$doc" 'AngleEndFrame' "doc names GLES frame boundary"
exit $fail
