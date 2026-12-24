#!/bin/bash
# P5-ANR-SHEET independent host gate (AC-35): AnrWatchdog stall behaviour via a fake sheet,
# plus source checks on the native sheet (Wait default + dismiss-only, Close -> terminate 0).
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
src="$here/../../src"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/anrind.XXXX)"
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
javac -nowarn -d "$out/cls" --release 21 -Xlint:-options -cp "$cp" ${sp[@]+"${sp[@]}"} "$root/runtime/java/test/AnrSheetIndependentTest.java" || {
  echo "FAIL javac"
  exit 1
}
mkdir -p "$out/logs"
MACAPK_LOG_LEVEL=9 java -cp "$out/cls:$cp" com.macapk.loader.AnrSheetIndependentTest "$out/logs" || fail=1

bridge="$src/cocoa_bridge.mm"
# Body of the native "show" and "finish" functions.
finish="$(awk '/^static void anr_sheet_finish/{p=1} p{print} p&&/^}/{exit}' "$bridge")"
show="$(awk '/^extern "C" void MacApkAnrSheetShow/{p=1} p{print} p&&/^}/{exit}' "$bridge")"

# Wait is added first (NSAlert's default button), Close second and destructive.
wl="$(printf '%s\n' "$show" | grep -n 'addButtonWithTitle:@"Wait"' | head -1 | cut -d: -f1)"
cl="$(printf '%s\n' "$show" | grep -n 'addButtonWithTitle:@"Close"' | head -1 | cut -d: -f1)"
if [ -n "$wl" ] && [ -n "$cl" ] && [ "$wl" -lt "$cl" ]; then ok "Wait is the first (default) button"; else bad "Wait is the first (default) button"; fi
if printf '%s\n' "$show" | grep -q 'hasDestructiveAction = YES'; then ok "Close is destructive"; else bad "Close is destructive"; fi

# macapk_terminate_now(0) appears exactly once, and only in the Close (second-button) branch.
n="$(printf '%s\n' "$finish" | grep -c 'macapk_terminate_now(0)')"
if [ "$n" = 1 ]; then ok "Close maps to macapk_terminate_now(0) once"; else bad "Close maps to macapk_terminate_now(0) once ($n)"; fi
close_branch="$(printf '%s\n' "$finish" | awk '/NSAlertSecondButtonReturn/{p=1} /else/{p=0} p')"
if printf '%s\n' "$close_branch" | grep -q 'macapk_terminate_now(0)'; then ok "terminate is inside the Close branch"; else bad "terminate is inside the Close branch"; fi
wait_branch="$(printf '%s\n' "$finish" | awk '/else/{p=1} p')"
if printf '%s\n' "$wait_branch" | grep -q 'terminate'; then bad "Wait branch does not terminate"; else ok "Wait branch does not terminate"; fi
exit $fail
