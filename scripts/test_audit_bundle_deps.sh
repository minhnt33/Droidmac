#!/usr/bin/env bash
# Contract test for scripts/audit_bundle_deps.sh (AC-10). Synthetic bundles only.
# Contract: `audit_bundle_deps.sh <X.app> [--sdk-map file]`; exit 0 clean, 1 on
# minos > 15.0 (numeric compare, unless raised by sdk-map) or on /opt/homebrew,
# /usr/local/Cellar, /usr/local/opt in load paths / LC_RPATH; 2 on usage error.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AUDIT="$HERE/audit_bundle_deps.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/audit-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
pass=0
fail=0
echo 'int f(void){return 1;}' >"$T/lib.c"
echo 'int f(void); int main(void){return f();}' >"$T/main.c"

# mk_lib <out> <minos> ; builds dylib stamped minos/sdk = minos
mk_lib() {
  xcrun clang -arch arm64 -dynamiclib -mmacosx-version-min=15.0 -o "$1" "$T/lib.c" -install_name "@rpath/$(basename "$1")" || return 1
  if [ "$2" != "15.0" ]; then
    vtool -set-build-version macos "$2" "$2" -replace -output "$1.tmp" "$1" >/dev/null 2>&1 && mv "$1.tmp" "$1" || return 1
  fi
}
# mk_bundle <name> -> prints path; clean exe+dylib at 15.0
mk_bundle() {
  local b="$T/$1.app"
  mkdir -p "$b/Contents/MacOS" "$b/Contents/Frameworks"
  echo '<plist/>' >"$b/Contents/Info.plist"
  mk_lib "$b/Contents/Frameworks/libok.dylib" 15.0
  xcrun clang -arch arm64 -mmacosx-version-min=15.0 -o "$b/Contents/MacOS/exe" "$T/main.c" \
    -L"$b/Contents/Frameworks" -lok -Wl,-rpath,@executable_path/../Frameworks
  echo "$b"
}
sign_all() { find "$1" -type f \( -name '*.dylib' -o -path '*/MacOS/exe' \) -exec codesign -f -s - {} \; >/dev/null 2>&1; }
# check <name> <expected-exit> <must-contain-or-empty> -- cmd...
check() {
  local name="$1" want="$2" needle="$3"
  shift 4
  local out rc
  out="$("$@" 2>&1)"
  rc=$?
  if [ "$rc" = "$want" ] && { [ -z "$needle" ] || printf '%s' "$out" | grep -qF -- "$needle"; }; then
    pass=$((pass + 1))
    echo "PASS: $name"
  else
    fail=$((fail + 1))
    echo "FAIL: $name (rc=$rc want=$want needle='$needle')"
    printf '%s\n' "$out" | tail -8
  fi
}

# 1 clean
b=$(mk_bundle clean)
sign_all "$b"
check "1 clean bundle exits 0" 0 "" -- bash "$AUDIT" "$b"

# 2 minos 26.0
b=$(mk_bundle m26)
mk_lib "$b/Contents/Frameworks/libnew26.dylib" 26.0
sign_all "$b"
check "2 minos 26.0 exits 1 and names file" 1 "libnew26.dylib" -- bash "$AUDIT" "$b"

# 3a minos 15.1 -> 1 ; 3b 14.0 -> 0
b=$(mk_bundle m151)
mk_lib "$b/Contents/Frameworks/lib151.dylib" 15.1
sign_all "$b"
check "3a minos 15.1 exits 1" 1 "lib151.dylib" -- bash "$AUDIT" "$b"
b=$(mk_bundle m140)
mk_lib "$b/Contents/Frameworks/lib140.dylib" 14.0
sign_all "$b"
check "3b minos 14.0 exits 0" 0 "" -- bash "$AUDIT" "$b"

# 3c patch level: 15.0.1 > 15.0
b=$(mk_bundle m1501)
mk_lib "$b/Contents/Frameworks/lib1501.dylib" 15.0.1
sign_all "$b"
check "3c minos 15.0.1 exits 1" 1 "lib1501.dylib" -- bash "$AUDIT" "$b"

# 4 numeric compare via sdk-map
b=$(mk_bundle m1510)
mk_lib "$b/Contents/Frameworks/libbig.dylib" 15.10
sign_all "$b"
echo '*libbig.dylib 15.9' >"$T/map159"
check "4a 15.10 over ceiling 15.9 exits 1" 1 "libbig.dylib" -- bash "$AUDIT" "$b" --sdk-map "$T/map159"
b=$(mk_bundle m159)
mk_lib "$b/Contents/Frameworks/libbig.dylib" 15.9
sign_all "$b"
echo '*libbig.dylib 15.10' >"$T/map1510"
check "4b 15.9 under ceiling 15.10 exits 0" 0 "" -- bash "$AUDIT" "$b" --sdk-map "$T/map1510"

# 5 LC_RPATH homebrew
b=$(mk_bundle rp)
install_name_tool -add_rpath /opt/homebrew/lib "$b/Contents/MacOS/exe"
sign_all "$b"
check "5 LC_RPATH /opt/homebrew exits 1 and names file" 1 "exe" -- bash "$AUDIT" "$b"

# 6 load path /usr/local/opt
b=$(mk_bundle lp)
install_name_tool -change "@rpath/libok.dylib" /usr/local/opt/foo/lib/libfoo.dylib "$b/Contents/MacOS/exe"
sign_all "$b"
check "6 load path /usr/local/opt exits 1 and names path" 1 "/usr/local/opt/foo/lib/libfoo.dylib" -- bash "$AUDIT" "$b"

# 7 sdk-map glob
b=$(mk_bundle map)
mk_lib "$b/Contents/Frameworks/libnew26.dylib" 26.0
sign_all "$b"
echo '*libnew26.dylib 26.0' >"$T/map_ok"
echo '*nomatch.dylib 26.0' >"$T/map_bad"
check "7a matching sdk-map glob exits 0" 0 "" -- bash "$AUDIT" "$b" --sdk-map "$T/map_ok"
check "7b non-matching sdk-map glob exits 1" 1 "libnew26.dylib" -- bash "$AUDIT" "$b" --sdk-map "$T/map_bad"

# 8 non-Mach-O ignored
b=$(mk_bundle nonmacho)
echo hello >"$b/Contents/Resources.txt"
echo '#!/bin/sh' >"$b/Contents/MacOS/script.sh"
echo '<plist version="26.0"/>' >"$b/Contents/Frameworks/data.plist"
sign_all "$b"
check "8 non-Mach-O files ignored exits 0" 0 "" -- bash "$AUDIT" "$b"

# 9 usage error
check "9 nonexistent bundle exits 2" 2 "" -- bash "$AUDIT" "$T/does-not-exist.app"

# 10 variant SDK stamps: -legacy must be sdk 12, canonical sdk 26
mk_variant() { # <bundle> <rel> <sdk>
  mk_lib "$1/Contents/$2" 15.0
  vtool -set-build-version macos 15.0 "$3" -replace -output "$1/Contents/$2.tmp" "$1/Contents/$2" >/dev/null 2>&1 && mv "$1/Contents/$2.tmp" "$1/Contents/$2"
}
b=$(mk_bundle variants_ok)
mkdir -p "$b/Contents/bin"
mk_variant "$b" bin/macapk-elfexec-legacy 12.0
mk_variant "$b" bin/macapk-elfexec 26.1
sign_all "$b"; codesign -f -s - "$b"/Contents/bin/* >/dev/null 2>&1
check "10a legacy sdk 12 + canonical sdk 26 exits 0" 0 "" -- bash "$AUDIT" "$b"
b=$(mk_bundle variants_swapped)
mkdir -p "$b/Contents/bin"
mk_variant "$b" bin/macapk-elfexec-legacy 26.1
mk_variant "$b" bin/macapk-elfexec 26.1
sign_all "$b"; codesign -f -s - "$b"/Contents/bin/* >/dev/null 2>&1
check "10b legacy file with sdk 26 exits 1" 1 "must be sdk 12" -- bash "$AUDIT" "$b"
b=$(mk_bundle variants_canon12)
mkdir -p "$b/Contents/bin"
mk_variant "$b" bin/macapk-elfexec 12.0
sign_all "$b"; codesign -f -s - "$b"/Contents/bin/* >/dev/null 2>&1
check "10c canonical file with sdk 12 exits 1" 1 "must be sdk 26" -- bash "$AUDIT" "$b"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
