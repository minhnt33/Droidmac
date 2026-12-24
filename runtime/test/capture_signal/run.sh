#!/bin/bash
# P3-CAPTURE host gate: signal teardown, idempotence, handler-body source check.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../src"
hdr="$src/macapk/pointer_capture.h"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/capsig.XXXX)"
fail=0
ok() { echo "PASS $1"; }
bad() {
  echo "FAIL $1"
  fail=1
}

clang++ -std=c++17 -Wall -Wextra -Werror -I"$src" -o "$out/h" "$here/harness.cpp" || {
  echo "FAIL build"
  exit 1
}

"$out/h" signal 2>"$out/sig.err" &
pid=$!
for _ in $(seq 1 50); do
  grep -q "\[harness\] ready" "$out/sig.err" && break
  sleep 0.1
done
kill -TERM "$pid"
wait "$pid"
rc=$?
n=$(grep -c '^\[capture\] released reason=signal main=1$' "$out/sig.err")
[ "$n" = 1 ] && ok "signal: exactly one 'released reason=signal main=1'" || bad "signal: release lines=$n"
[ "$rc" = 143 ] && ok "signal: exits by SIGTERM (rc=143)" || bad "signal: rc=$rc"
if grep -qi "crash\|abort\|segmentation" "$out/sig.err"; then bad "signal: crash text in output"; else ok "signal: no crash output"; fi
if find ~/Library/Logs/DiagnosticReports -name 'h-*.ips' -newer "$out/h" 2>/dev/null | grep -q .; then
  bad "signal: crash report written"
else
  ok "signal: no crash report"
fi

for mode in resign-close close-exit; do
  "$out/h" "$mode" 2>"$out/$mode.err"
  rc=$?
  n=$(grep -c '^\[capture\] released' "$out/$mode.err")
  if [ "$rc" = 0 ] && [ "$n" = 1 ]; then ok "$mode: one release, no crash"; else bad "$mode: rc=$rc releases=$n"; fi
done

body="$(awk '/P3-CAPTURE handler begin/{f=1;next}/P3-CAPTURE handler end/{f=0}f' "$hdr")"
stripped="$(echo "$body" | sed 's/^[[:space:]]*//')"
expected='inline void signal_handler(int sig) {
const int saved_errno = errno;
pending_signal() = sig;
(void)write(wake_write_fd(), "x", 1);
errno = saved_errno;
}'
if [ "$stripped" = "$expected" ]; then ok "handler body is only the flag store and write(2)"; else bad "handler body differs: $stripped"; fi
if echo "$body" | grep -Eq 'NS|CG[A-Z]|objc|dispatch_|\[|fprintf|malloc'; then bad "handler references ObjC/CG/AppKit symbol"; else ok "handler has no ObjC/CG/AppKit symbol"; fi

exit $fail
