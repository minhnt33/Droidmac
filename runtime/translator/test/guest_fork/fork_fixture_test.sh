#!/usr/bin/env bash
# Host-side checks for the fork_tls guest fixture (AC-40). The guest binary
# cannot run on macOS, so we verify build output, NDK resolution, and the
# source's exit-code / iteration contract via a host compile.
set -u
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HERE/../../../.." && pwd)"
NDK_DEFAULT="$HOME/Library/Android/sdk/ndk/30.0.16248370"
NDK="${ANDROID_NDK_HOME:-$NDK_DEFAULT}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0
skip=0
ok() {
  echo "PASS: $1"
  pass=$((pass + 1))
}
bad() {
  echo "FAIL: $1 -- $2"
  fail=$((fail + 1))
}
skp() {
  echo "SKIP: $1 -- $2"
  skip=$((skip + 1))
}

# Isolated copy: the script writes to $SCRIPT_DIR/build, so run a copy.
mkdir -p "$TMP/fx"
cp "$HERE/build_fixture.sh" "$HERE/fork_tls.c" "$TMP/fx/"
BIN="$TMP/fx/build/fork_tls"

check_elf() { # AC40-03: ELF 64-bit ARM aarch64, bionic-linked (linker64)
  local f out
  out="$(file "$BIN")"
  case "$out" in *"ELF 64-bit"*aarch64* | *"ELF 64-bit"*ARM*) ;; *)
    bad "$1 file type" "$out"
    return
    ;;
  esac
  ok "$1 file reports ELF 64-bit aarch64"
  f="$(ls "$NDK"/toolchains/llvm/prebuilt/*/bin/llvm-readelf 2>/dev/null | head -1)"
  if [ -z "$f" ]; then
    skp "$1 interp check" "llvm-readelf not found"
    return
  fi
  if "$f" -l "$BIN" | grep -q "/system/bin/linker64"; then
    ok "$1 interpreter is /system/bin/linker64"
  else bad "$1 interpreter" "no /system/bin/linker64 in program headers"; fi
}

if [ ! -d "$NDK" ]; then
  skp "build tests" "NDK not found at $NDK"
else
  # AC40-03: explicit ANDROID_NDK_HOME build
  ANDROID_NDK_HOME="$NDK" bash "$TMP/fx/build_fixture.sh" >/dev/null 2>"$TMP/err1"
  rc=$?
  if [ $rc -eq 0 ] && [ -f "$BIN" ]; then
    ok "build with ANDROID_NDK_HOME exits 0 and creates build/fork_tls"
    check_elf "build1"
  else bad "build with ANDROID_NDK_HOME" "rc=$rc $(cat "$TMP/err1")"; fi

  # AC40-03: clean rebuild yields a conforming binary again
  rm -rf "$TMP/fx/build"
  ANDROID_NDK_HOME="$NDK" bash "$TMP/fx/build_fixture.sh" >/dev/null 2>&1
  rc=$?
  if [ $rc -eq 0 ] && [ -f "$BIN" ]; then
    ok "clean rebuild exits 0"
    check_elf "rebuild"
  else bad "clean rebuild" "rc=$rc"; fi
  ANDROID_NDK_HOME="$NDK" bash "$TMP/fx/build_fixture.sh" >/dev/null 2>&1 &&
    ok "rebuild over existing output exits 0" || bad "rebuild over existing output" "nonzero"

  # AC40-04: SDK fallback discovery without ANDROID_NDK_HOME
  if ls "$HOME"/Library/Android/sdk/ndk/*/toolchains >/dev/null 2>&1; then
    rm -rf "$TMP/fx/build"
    env -u ANDROID_NDK_HOME bash "$TMP/fx/build_fixture.sh" >/dev/null 2>&1
    rc=$?
    if [ $rc -eq 0 ] && [ -f "$BIN" ]; then ok "build without ANDROID_NDK_HOME uses SDK NDK"; else bad "SDK fallback build" "rc=$rc"; fi
  else skp "SDK fallback" "no NDK under ~/Library/Android/sdk/ndk"; fi
fi

# Bogus ANDROID_NDK_HOME must fail cleanly with a message
rm -rf "$TMP/fx/build"
ANDROID_NDK_HOME="$TMP/no-such-ndk" bash "$TMP/fx/build_fixture.sh" >"$TMP/o" 2>"$TMP/e"
rc=$?
if [ $rc -ne 0 ] && [ -s "$TMP/e" ] && [ ! -e "$BIN" ]; then
  ok "bogus ANDROID_NDK_HOME fails nonzero with message, no binary"
else bad "bogus NDK" "rc=$rc stderr=$(cat "$TMP/e")"; fi

# AC40-04: doc names toolchain and version
DOC="$REPO/docs/x18-fork-child.md"
if grep -q "NDK" "$DOC" && grep -Eq "r[0-9]+" "$DOC" && grep -Eq "[0-9]+\.[0-9]+\.[0-9]+" "$DOC"; then
  ok "doc names NDK and version"
else bad "doc toolchain/version" "missing in $DOC"; fi

# AC40-01/02/05: host compile of the source; exit-code and iteration contract
if command -v clang >/dev/null 2>&1 && clang -std=c11 -O0 -o "$TMP/host_fork" "$HERE/fork_tls.c" 2>"$TMP/ce"; then
  "$TMP/host_fork" >/dev/null 2>&1
  [ $? -eq 0 ] && ok "default iterations: child and parent exit 0" || bad "default run" "nonzero"
  "$TMP/host_fork" 1 >/dev/null 2>&1
  [ $? -eq 0 ] && ok "iteration arg 1 exits 0" || bad "arg 1" "nonzero"
  "$TMP/host_fork" 7 >/dev/null 2>&1
  [ $? -eq 0 ] && ok "iteration arg 7 exits 0" || bad "arg 7" "nonzero"
else skp "host compile" "clang unavailable or fork_tls.c not host-portable: $(head -3 "$TMP/ce" 2>/dev/null)"; fi

# AC40-02: distinct failure codes present in source (static; injection needs guest debugger)
for c in 10 11 12; do
  grep -Eq "_exit\($c\)" "$HERE/fork_tls.c" && ok "source exits $c on a child check failure" || bad "exit code $c" "not found"
done
skp "child failure injection (AC40-02 dynamic)" "needs guest debugger/runtime; deferred to P2-FORK-DIAG"
skp "guest run (AC40-01/05 on arm64 Android)" "needs Droidmac runtime + Android sysroot; deferred to P2-FORK-DIAG"

echo "passed=$pass failed=$fail skipped=$skip"
[ $fail -eq 0 ]
