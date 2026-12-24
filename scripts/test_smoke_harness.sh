#!/usr/bin/env bash
# Host gate for scripts/smoke.sh (P5-SMOKE-HARNESS): needs no runtime, no bundle and no real APK.
# Proves the harness exits 1 on a sha256 mismatch and on a log that lacks the eager x18 line.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SMOKE="$ROOT/scripts/smoke.sh"
T="$(mktemp -d /tmp/w13t/smoke-gate.XXXXXX 2>/dev/null || { mkdir -p /tmp/w13t && mktemp -d /tmp/w13t/smoke-gate.XXXXXX; })"
trap 'rm -rf "$T"' EXIT
FAILS=0

expect_rc() { # <want> <name> cmd...
  local want="$1" name="$2" rc
  shift 2
  "$@" >"$T/out.txt" 2>&1
  rc=$?
  if [[ "$rc" -eq "$want" ]]; then
    echo "PASS: $name (rc=$rc)"
  else
    echo "FAIL: $name: wanted rc=$want, got rc=$rc"
    cat "$T/out.txt"
    FAILS=$((FAILS + 1))
  fi
}

printf 'not really an apk' >"$T/fake.apk"
GOOD="$(shasum -a 256 "$T/fake.apk" | cut -d' ' -f1)"
BAD="$(printf '%064d' 0)"

manifest() { # <file> <sha256>
  printf '{"cache_dir":"%s","apks":[{"id":"fake","role":"t","version":"1","path":"%s","sha256":"%s"}]}\n' "$T" "$T/fake.apk" "$2" >"$1"
}

manifest "$T/good.json" "$GOOD"
manifest "$T/bad.json" "$BAD"
manifest "$T/todo.json" "TODO"
expect_rc 0 "matching sha256 verifies" "$SMOKE" --apks "$T/good.json" --offline --verify-apks
expect_rc 1 "sha256 mismatch exits 1" "$SMOKE" --apks "$T/bad.json" --offline --verify-apks
expect_rc 1 "sha256 mismatch exits 1 on a full run" "$SMOKE" --apks "$T/bad.json" --offline --bundle "$T/none.app"
expect_rc 1 "unpinned (TODO) sha256 exits 1" "$SMOKE" --apks "$T/todo.json" --offline --verify-apks
mv "$T/fake.apk" "$T/moved.apk"
expect_rc 1 "missing APK exits 1" "$SMOKE" --apks "$T/good.json" --offline --verify-apks

printf '{"apks":[{"id":"real","path":"~/Projects/animal-drop/SH-0.1.2.apk","sha256":"%s"}]}\n' "$BAD" >"$T/tilde.json"
expect_rc 1 "tilde path expands and mismatch exits 1" "$SMOKE" --apks "$T/tilde.json" --offline --verify-apks

printf '[x18] variant=legacy have_api=0 survives=1 pid=4242\n[x18] variant=legacy have_api=0 survives=1 pid=4243\n' >"$T/ok.log"
printf 'angle: first frame presented\nno x18 here\n' >"$T/missing.log"
printf '[x18] variant=legacy have_api=0 survives=1 pid=4242\n' >"$T/partial.log"
printf '[x18] variant=canonical have_api=0 survives=0 pid=4242\n' >"$T/dead.log"
expect_rc 0 "log with an x18 line per pid passes" "$SMOKE" --check-x18 "$T/ok.log" legacy 4242 4243
expect_rc 1 "fake log lacking the x18 line exits 1" "$SMOKE" --check-x18 "$T/missing.log" legacy 4242
expect_rc 1 "one pid without an x18 line exits 1" "$SMOKE" --check-x18 "$T/partial.log" legacy 4242 4243
expect_rc 1 "survives=0 exits 1" "$SMOKE" --check-x18 "$T/dead.log" canonical 4242
expect_rc 1 "wrong variant exits 1" "$SMOKE" --check-x18 "$T/ok.log" canonical 4242
expect_rc 1 "no pids exits 1" "$SMOKE" --check-x18 "$T/ok.log" legacy 2>/dev/null

python3 -I - "$T" <<'PY'
import struct, sys, zlib
t = sys.argv[1]
def png(path, pixel):
    w = h = 16
    rows = b"".join(b"\x00" + b"".join(pixel(x, y) for x in range(w)) for y in range(h))
    def chunk(k, d): return struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d) & 0xffffffff)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
png(t + "/blank.png", lambda x, y: b"\x00\x00\x00")
png(t + "/rich.png", lambda x, y: bytes([x * 15, y * 15, (x * y) & 255]))
PY
expect_rc 1 "blank self_capture PNG exits 1" "$SMOKE" --check-png "$T/blank.png"
expect_rc 0 "non-blank self_capture PNG passes" "$SMOKE" --check-png "$T/rich.png"

cat >"$T/flip-stub.sh" <<'STUB'
#!/usr/bin/env bash
printf 'A=%s\nB=%s\nARGS=%s\n' "$SMOKE_APK_A" "$SMOKE_APK_B" "$*" >"$FLIP_STUB_OUT"
exit "${FLIP_STUB_RC:-0}"
STUB
chmod +x "$T/flip-stub.sh"
cp "$T/moved.apk" "$T/fake.apk"
cp "$T/moved.apk" "$T/fake2.apk"
printf '{"cache_dir":"%s","flip_apks":["a","b"],"apks":[{"id":"a","path":"%s","sha256":"%s"},{"id":"b","path":"%s","sha256":"%s"}]}\n' \
  "$T" "$T/fake.apk" "$GOOD" "$T/fake2.apk" "$GOOD" >"$T/flip.json"
printf '{"cache_dir":"%s","flip_apks":["a","nope"],"apks":[{"id":"a","path":"%s","sha256":"%s"}]}\n' \
  "$T" "$T/fake.apk" "$GOOD" >"$T/flipbad.json"
flip_run() { FLIP_STUB_OUT="$T/flip-seen.txt" FLIP_STUB_RC="$1" "$SMOKE" --apks "$T/flip.json" --offline --flip-only --flip-script "$T/flip-stub.sh" --out "$T/flip-result.json"; }
expect_rc 0 "flip step runs and passes" flip_run 0
if grep -qx "A=$T/fake.apk" "$T/flip-seen.txt" && grep -qx "B=$T/fake2.apk" "$T/flip-seen.txt"; then
  echo "PASS: flip invoked with the two pinned paths as SMOKE_APK_A/B"
else
  echo "FAIL: flip stub saw: $(tr '\n' ' ' <"$T/flip-seen.txt")"
  FAILS=$((FAILS + 1))
fi
expect_rc 1 "flip failure exits 1" flip_run 1
expect_rc 1 "flip_apks naming an unpinned id exits 1" "$SMOKE" --apks "$T/flipbad.json" --offline --flip-only --flip-script "$T/flip-stub.sh" --out "$T/flip-result2.json"

mkdir -p "$T/wtree/home/Library/Logs/macapk"
: >"$T/wapp.log"
sleep 30 &
LIVE_PID=$!
expect_rc 0 "watch-window: live process, no hs_err for the whole window passes" "$SMOKE" --watch-window "$T/wapp.log" "$T/wtree" 2 "$LIVE_PID"
(sleep 1 && : >"$T/wtree/home/Library/Logs/macapk/hs_err_pid99999.log") &
expect_rc 1 "watch-window: hs_err written after the capture but inside the window fails" "$SMOKE" --watch-window "$T/wapp.log" "$T/wtree" 4 "$LIVE_PID"
wait $! 2>/dev/null
rm -f "$T/wtree/home/Library/Logs/macapk/"*
kill "$LIVE_PID" 2>/dev/null
wait "$LIVE_PID" 2>/dev/null
expect_rc 1 "watch-window: process gone before the window ends fails" "$SMOKE" --watch-window "$T/wapp.log" "$T/wtree" 2 "$LIVE_PID"
printf 'java: hs_err_pid123.log written\n' >"$T/wapp.log"
expect_rc 1 "watch-window: hs_err text in the log fails" "$SMOKE" --watch-window "$T/wapp.log" "$T/wtree" 2 "$$"

# hs_err files that predate an app's launch (HS_BASE) belong to an earlier app of the same HOME and must not count.
: >"$T/wapp.log"
: >"$T/wtree/home/Library/Logs/macapk/hs_err_pid88888.log"
expect_rc 1 "watch-window: a new hs_err file fails" "$SMOKE" --watch-window "$T/wapp.log" "$T/wtree" 2 "$$"
HS_BASE="|$T/wtree/home/Library/Logs/macapk/hs_err_pid88888.log|" expect_rc 0 "watch-window: an hs_err file from the baseline (earlier app) is ignored" "$SMOKE" --watch-window "$T/wapp.log" "$T/wtree" 2 "$$"
rm -f "$T/wtree/home/Library/Logs/macapk/"*

expect_rc 0 "--only / --trees / --require-paths are accepted" "$SMOKE" --apks "$T/good.json" --offline --verify-apks --only c --trees other --require-paths

mkdir -p "$T/fhome/Library/Application Support/Droidmac"
FP() { "$SMOKE" --live-fingerprint "$T/fhome"; }
FP >"$T/fp1.txt"
FP >"$T/fp2.txt"
if cmp -s "$T/fp1.txt" "$T/fp2.txt"; then echo "PASS: live-dir fingerprint is stable when untouched"; else
  echo "FAIL: live-dir fingerprint changed with no write"
  FAILS=$((FAILS + 1))
fi
touch -t 202001010000 "$T/fhome/Library/Application Support/Droidmac/runtime-variant"
FP >"$T/fp3.txt"
if ! cmp -s "$T/fp2.txt" "$T/fp3.txt" && grep -q 'runtime-variant: present' "$T/fp3.txt"; then
  echo "PASS: live-dir fingerprint detects a new runtime-variant"
else
  echo "FAIL: fingerprint missed a new runtime-variant file"
  FAILS=$((FAILS + 1))
fi
FP >"$T/fp4.txt"
touch -t 202101010000 "$T/fhome/Library/Application Support/Droidmac/runtime-variant"
FP >"$T/fp5.txt"
if ! cmp -s "$T/fp4.txt" "$T/fp5.txt"; then echo "PASS: live-dir fingerprint detects an mtime change"; else
  echo "FAIL: fingerprint missed an mtime change"
  FAILS=$((FAILS + 1))
fi

printf '{"apks":[{"id":"c","path":"%s","sha256":"%s","env":{"K":"a,b"}}]}\n' "$T/moved.apk" "$GOOD" >"$T/comma.json"
expect_rc 2 "env value containing a comma is rejected" "$SMOKE" --apks "$T/comma.json" --offline --verify-apks

echo "failures: $FAILS"
[[ "$FAILS" -eq 0 ]]
