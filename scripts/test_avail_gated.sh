#!/usr/bin/env bash
# P1-AVAIL-GATED: the runtime sources must compile at the macOS 15.0 floor under
# -Werror=unguarded-availability-new, with the flags runtime/CMakeLists.txt gives them.
# Mirrors the real build: C++/ObjC++ at -std=gnu++17 (CMAKE_*_STANDARD 17), no
# -fobjc-arc for these four files (CMakeLists ARC list does not name them).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RT="$ROOT/runtime"
PASS=0
FAIL=0
SKIP=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

ok() {
  echo "PASS: $1"
  PASS=$((PASS + 1))
}
bad() {
  echo "FAIL: $1 -- $2"
  FAIL=$((FAIL + 1))
}
skip() {
  echo "SKIP: $1 -- $2"
  SKIP=$((SKIP + 1))
}

BASE=(-fsyntax-only -mmacosx-version-min=15.0 -Werror=unguarded-availability-new -arch arm64
  '-DMACAPK_VERSION_STR="1.0.2404"'
  -Iinclude -I/opt/homebrew/opt/openjdk@21/include -I/opt/homebrew/opt/openjdk@21/include/darwin
  -I/opt/homebrew/opt/capstone/include -I/opt/homebrew/opt/libpng/include
  -Itranslator/include -Itranslator/src/arm32rc)

ANGLE_INC="$ROOT/thirdparty/angle-prebuilt/include"
[ -d "$ROOT/thirdparty/angle/include" ] && ANGLE_INC="$ROOT/thirdparty/angle/include"
VPX_PREFIX="$(brew --prefix libvpx 2>/dev/null || true)"
VPX_INC="$VPX_PREFIX/include"

# check_file <label> <src> <lang-args...> -- <extra flags...>
check_file() {
  local label="$1" src="$2"
  shift 2
  local langargs=() extra=()
  while [ "$1" != "--" ]; do
    langargs+=("$1")
    shift
  done
  shift
  extra=("$@")
  local out rc
  out="$(cd "$RT" && xcrun clang "${langargs[@]}" "${BASE[@]}" ${extra[@]+"${extra[@]}"} "$src" 2>&1)"
  rc=$?
  local errs avail
  errs="$(printf '%s\n' "$out" | grep -c 'error:')"
  avail="$(printf '%s\n' "$out" | grep -cE 'unguarded-availability|is only available on macOS')"
  if [ "$rc" -eq 0 ] && [ "$errs" -eq 0 ] && [ "$avail" -eq 0 ]; then
    ok "$label"
  else
    bad "$label" "exit=$rc errors=$errs availability_diags=$avail"
    printf '%s\n' "$out" | grep -E 'error:|unguarded-availability|is only available' | head -10 | sed 's/^/    /'
  fi
}

ANGLE_OK=0
[ -f "$ANGLE_INC/GLES2/gl2.h" ] && ANGLE_OK=1
VPX_OK=0
[ -f "$VPX_INC/vpx/vpx_decoder.h" ] && VPX_OK=1

if [ $ANGLE_OK -eq 1 ]; then
  check_file "cocoa_bridge.mm" src/cocoa_bridge.mm -x objective-c++ -std=gnu++17 -- -DMACAPK_HAS_ANGLE=1 "-I$ANGLE_INC"
  check_file "native_methods.cpp" src/native_methods.cpp -x c++ -std=gnu++17 -- -DMACAPK_HAS_ANGLE=1 "-I$ANGLE_INC"
else
  skip "cocoa_bridge.mm" "ANGLE include dir missing: $ANGLE_INC"
  skip "native_methods.cpp" "ANGLE include dir missing: $ANGLE_INC"
fi
if [ $VPX_OK -eq 1 ]; then
  check_file "video_vp8_decode.mm" src/video_vp8_decode.mm -x objective-c++ -std=gnu++17 -- "-I$VPX_INC"
  check_file "video_vp9_decode.mm" src/video_vp9_decode.mm -x objective-c++ -std=gnu++17 -- "-I$VPX_INC"
else
  skip "video_vp8_decode.mm" "libvpx include dir missing: '$VPX_INC'"
  skip "video_vp9_decode.mm" "libvpx include dir missing: '$VPX_INC'"
fi

# ---- negative control: the flag must be live ----
# +[NSImageSymbolConfiguration configurationWithVariableValueMode:] is
# API_AVAILABLE(macos(26.0)) in NSImage.h of the active SDK.
SDK="$(xcrun --show-sdk-path)"
if ! grep -q 'configurationWithVariableValueMode:.*API_AVAILABLE(macos(26.0))' "$SDK/System/Library/Frameworks/AppKit.framework/Headers/NSImage.h" 2>/dev/null; then
  skip "negative control (unguarded call fails)" "SDK has no macOS 26-only API to probe"
  skip "negative control (guarded call passes)" "SDK has no macOS 26-only API to probe"
else
  cat >"$TMP/unguarded.m" <<'EOF'
#import <AppKit/AppKit.h>
void f(void) { (void)[NSImageSymbolConfiguration configurationWithVariableValueMode:NSImageSymbolVariableValueModeColor]; }
EOF
  cat >"$TMP/guarded.m" <<'EOF'
#import <AppKit/AppKit.h>
void f(void) {
  if (@available(macOS 26.0, *)) {
    (void)[NSImageSymbolConfiguration configurationWithVariableValueMode:NSImageSymbolVariableValueModeColor];
  }
}
EOF
  CF=(-fsyntax-only -mmacosx-version-min=15.0 -Werror=unguarded-availability-new -arch arm64 -x objective-c)
  out="$(xcrun clang "${CF[@]}" "$TMP/unguarded.m" 2>&1)"
  rc=$?
  if [ $rc -ne 0 ] && printf '%s\n' "$out" | grep -qE 'unguarded-availability|is only available on macOS'; then
    ok "negative control: unguarded macOS-26 call is rejected"
  else
    bad "negative control: unguarded macOS-26 call is rejected" "exit=$rc; flag not live? $(printf '%s' "$out" | head -3)"
  fi
  out="$(xcrun clang "${CF[@]}" "$TMP/guarded.m" 2>&1)"
  rc=$?
  if [ $rc -eq 0 ] && ! printf '%s\n' "$out" | grep -qE 'error:|unguarded-availability'; then
    ok "negative control: @available-guarded macOS-26 call passes"
  else
    bad "negative control: @available-guarded macOS-26 call passes" "exit=$rc $(printf '%s' "$out" | head -3)"
  fi
fi

echo "$PASS passed, $FAIL failed ($SKIP skipped)"
[ "$FAIL" -eq 0 ]
