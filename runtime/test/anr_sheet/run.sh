#!/bin/bash
# P5-ANR-SHEET host gate: AnrWatchdog's stall decision (sheet + dump in the logs dir)
# driven with a fake sheet, plus the native wiring: Wait only dismisses, Close takes the
# clean quit, and the Java natives are bound.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
src="$here/../../src"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/anrsheet.XXXX)"
fail=0
ok() { echo "PASS $1"; }
bad() {
  echo "FAIL $1"
  fail=1
}
jar="$root/thirdparty/apache-http-legacy/org.apache.http.legacy.jvm.jar"
cp="$jar"
sp=(-sourcepath "$root/runtime/java")
if [ -n "${MACAPK_JAVA_CLASSES:-}" ]; then
  cp="$MACAPK_JAVA_CLASSES:$jar"
  sp=()
fi
javac -nowarn -d "$out/cls" --release 21 -Xlint:-options -cp "$cp" ${sp[@]+"${sp[@]}"} "$root/runtime/java/test/AnrSheetTest.java" || {
  echo "FAIL javac"
  exit 1
}
mkdir -p "$out/logs"
MACAPK_LOG_LEVEL=9 java -cp "$out/cls:$cp" com.macapk.loader.AnrSheetTest "$out/logs" || fail=1

expect() {
  if grep -qF -- "$2" "$1"; then ok "$3"; else bad "$3"; fi
}
expect "$src/cocoa_bridge.mm" 'if (code == NSAlertSecondButtonReturn) {' "Close is the second button"
expect "$src/cocoa_bridge.mm" 'ANR sheet: Close chosen; exiting cleanly' "Close logs a clean exit"
expect "$src/cocoa_bridge.mm" 'ANR sheet: Wait chosen' "Wait is its own branch"
expect "$src/native_methods.cpp" '"com/macapk/loader/AnrWatchdog", kAnrSheet' "Java natives bound"
expect "$src/native_methods.cpp" 'MacApkAnrSheetShow(c);' "show reaches the sheet"
exit $fail
