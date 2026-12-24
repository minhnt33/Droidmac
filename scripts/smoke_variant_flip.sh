#!/usr/bin/env bash
# P2-SMOKE-FLIP (F-0): flip the runtime variant on an ISOLATED tree, restage,
# launch two real apps, and assert the flip neither corrupts a sealed bundle nor
# restages twice nor kills a running sibling.
#
# Isolation: MACAPK_RUNTIME_ROOT short-circuits ensureStaged (InstallCore.swift),
# so it cannot carry a restage. The real isolation seam is HOME: Paths.supportDir,
# the runtime/ stage, the variant override file (set-variant writes
# <supportDir>/runtime-variant), run/ pidfiles and ~/Library/Logs/macapk all
# derive from it. HOME/CFFIXED_USER_HOME point at a temp tree, the generated
# wrappers go to MACAPK_SYSTEM_APPS_DIR, and MACAPK_KEEP_BACKGROUND=1 stops
# StaleBackground from killing the user's own macapk-runtime processes.
#
# The helper and stub are compiled from this checkout into a COPY of the
# bundle, so the sidecar logic under test is present and the shipped bundle
# (build/dist, /Applications) is never modified.
#
# usage: scripts/smoke_variant_flip.sh [--transcript FILE]
#   SMOKE_APK_A / SMOKE_APK_B  override the two APKs (default: the Smash
#                              automation APK and the Master Duel xapk on disk)
#   SMOKE_BUNDLE               source bundle (default build/dist/Droidmac.app)
#   SMOKE_KEEP=1               keep the temp tree for inspection
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TRANSCRIPT="$ROOT/docs/smoke-flip-15.8.txt"
if [[ "${1:-}" == "--transcript" ]]; then TRANSCRIPT="${2:?}"; fi
SRC_BUNDLE="${SMOKE_BUNDLE:-$ROOT/build/dist/Droidmac.app}"
APK_A="${SMOKE_APK_A:-/Users/minhnt/Projects/smash-fest/.claude/worktrees/oneflow/feature-mitest-device-tests-smash-fest-android/Builds/Automation/SmashSuperMarket-automation.apk}"
APK_B="${SMOKE_APK_B:-/Users/minhnt/Downloads/Yu-Gi-Oh!+Master+Duel_2.9.0_APKPure.xapk}"
LIVE_SUPPORT="$HOME/Library/Application Support/Droidmac"

T="$(mktemp -d /tmp/smoke-flip.XXXXXX)"
LIVE_VARIANT_BEFORE="$(cat "$LIVE_SUPPORT/runtime-variant" 2>/dev/null || echo ABSENT)"
LIVE_STAGE_BEFORE="$(shasum "$LIVE_SUPPORT/runtime/bin/macapk-elfexec" 2>/dev/null | cut -d' ' -f1)"
RC=0
PASS_N=0 FAIL_N=0
STARTED_PIDS=()

mkdir -p "$(dirname "$TRANSCRIPT")"
: >"$TRANSCRIPT"
say() { printf '%s\n' "$*" | tee -a "$TRANSCRIPT"; }
pass() {
  PASS_N=$((PASS_N + 1))
  say "PASS: $*"
}
fail() {
  FAIL_N=$((FAIL_N + 1))
  say "FAIL: $*"
}

SMOKE_HOME="$T/home"
APPS="$T/apps"
CANON="$T/Droidmac.app"
HELPER="$CANON/Contents/bin/macapk-installhelper"
SUPPORT="$SMOKE_HOME/Library/Application Support/Droidmac"
LOGS="$SMOKE_HOME/Library/Logs/macapk"
STAGED="$SUPPORT/runtime"

cleanup() {
  local p
  for p in $(smoke_pids); do kill -TERM "$p" 2>/dev/null || true; done
  for p in "${STARTED_PIDS[@]:-}"; do [[ -n "$p" ]] && kill -TERM "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(smoke_pids); do kill -KILL "$p" 2>/dev/null || true; done
  local w
  for w in "$APPS"/*.app; do
    [[ -d "$w" ]] && /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$w" >/dev/null 2>&1
  done
  if [[ "${SMOKE_KEEP:-0}" != 1 ]]; then rm -rf "$T"; else say "kept temp tree: $T"; fi
}
trap cleanup EXIT

# Processes whose executable or arguments live under the temp tree: ours only.
smoke_pids() { ps -axo pid=,command= | grep -F "$T" | grep -v "grep -F" | awk '{print $1}' | grep -vx "$$" || true; }

env_smoke() {
  env -u MACAPK_RUNTIME_ROOT -u DROIDMAC_FORCE_RUNTIME HOME="$SMOKE_HOME" CFFIXED_USER_HOME="$SMOKE_HOME" \
    MACAPK_CANONICAL_APP="$CANON" MACAPK_SYSTEM_APPS_DIR="$APPS" MACAPK_USER_APPS_DIR="$APPS" \
    MACAPK_KEEP_BACKGROUND=1 "$@"
}

say "== Droidmac variant-flip smoke (P2-SMOKE-FLIP) =="
say "date:        $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say "sw_vers:     $(sw_vers | tr '\n\t' '; ')"
say "checkout:    $(git -C "$ROOT" rev-parse --short HEAD) (launcher compiled from this tree)"
say "bundle id:   $(tr '\n' ' ' <"$SRC_BUNDLE/Contents/Resources/build-id.txt")"
say "temp root:   $T  (HOME override; live tree untouched: $LIVE_SUPPORT)"
say ""

[[ -d "$SRC_BUNDLE" ]] || {
  say "FAIL: source bundle missing: $SRC_BUNDLE"
  exit 2
}
for f in "$APK_A" "$APK_B"; do [[ -f "$f" ]] || {
  say "FAIL: apk missing: $f"
  exit 2
}; done
mkdir -p "$SMOKE_HOME/Library" "$APPS"

# --- build the launcher pieces under test into a COPY of the bundle -----------
say "-- build: copy bundle, compile installhelper + app stub from HEAD"
cp -R "$SRC_BUNDLE" "$CANON"
echo "enum BuildInfo { static let id = \"smoke-$(git -C "$ROOT" rev-parse --short HEAD)\" }" >"$T/BuildInfo.swift"
L="$ROOT/launcher"
FLAGS=(-O -parse-as-library -target arm64-apple-macos15.0 -framework AppKit)
mkdir -p "$CANON/Contents/Resources/appstub"
swiftc "${FLAGS[@]}" -o "$HELPER" "$L/InstallHelperMain.swift" "$L/InstallCore.swift" \
  "$L/BundleGenerator.swift" "$T/BuildInfo.swift" >"$T/build-helper.log" 2>&1 &
BP1=$!
swiftc "${FLAGS[@]}" -o "$CANON/Contents/Resources/appstub/MacApkAppStub" \
  "$L/AppStubMain.swift" "$L/InstallCore.swift" >"$T/build-stub.log" 2>&1 &
BP2=$!
wait $BP1 || {
  say "FAIL: helper build"
  cat "$T/build-helper.log" | tee -a "$TRANSCRIPT"
  exit 2
}
wait $BP2 || {
  say "FAIL: stub build"
  cat "$T/build-stub.log" | tee -a "$TRANSCRIPT"
  exit 2
}
codesign --force --sign - --identifier com.droidmac.appstub "$CANON/Contents/Resources/appstub/MacApkAppStub" >/dev/null 2>&1
if strings -a "$HELPER" | grep -q 'staged-variant.json'; then
  say "build: sidecar logic (staged-variant.json) present in rebuilt helper"
else
  say "FAIL: rebuilt helper lacks staged-variant.json"
  exit 2
fi

# --- install two apps into the isolated tree ----------------------------------
say ""
say "-- install two apps (isolated HOME + wrapper dir)"
for apk in "$APK_A" "$APK_B"; do
  env_smoke "$HELPER" install --apk "$apk" --source finder --no-ui >>"$T/install.log" 2>&1 ||
    {
      say "FAIL: install $apk"
      tail -20 "$T/install.log" | tee -a "$TRANSCRIPT"
      exit 2
    }
done
WRAPPERS=("$APPS"/*.app)
say "wrappers: ${WRAPPERS[*]##*/}"
[[ ${#WRAPPERS[@]} -ge 2 ]] || {
  say "FAIL: expected 2 wrappers, got ${#WRAPPERS[@]}"
  exit 2
}
APP_A="${WRAPPERS[0]}"
APP_B="${WRAPPERS[1]}"
exe_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$1/Contents/Info.plist"; }

sidecar_variant() { /usr/bin/python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["variant"])' "$STAGED/../staged-variant.json" 2>/dev/null ||
  /usr/bin/python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["variant"])' "$STAGED/staged-variant.json" 2>/dev/null || echo unknown; }
# codesign --verify fails on every generated wrapper here, live /Applications/Master-Duel.app included
# ("code has no resources but signature indicates they must be present"), so it cannot
# discriminate. A rewritten sealed bundle shows up as a changed fingerprint instead.
# Info.plist is excluded on purpose: the stub self-heals it on first launch (InstallCore.swift:1136, "generated bundles are never code-signed: a plain rewrite"), flip or no flip.
seal_listing() {
  local w exe
  for w in "$APP_A" "$APP_B"; do
    exe="$(exe_of "$w")"
    (cd "$w" && find Contents/_CodeSignature -type f -exec shasum {} + 2>/dev/null | sort
      shasum "Contents/MacOS/$exe"
      find Contents -maxdepth 2 -type l ! -name '.*' -exec sh -c 'printf "%s -> %s\n" "$1" "$(readlink "$1")"' _ {} \; | sort)
  done
}
seal_fingerprint() { seal_listing | shasum | cut -d" " -f1; }
staged_elfexec_sha() { shasum "$STAGED/bin/macapk-elfexec" 2>/dev/null | cut -d' ' -f1; }

# --- baseline stage on the original (auto) variant ----------------------------
say ""
say "-- baseline: stage the original variant (override=auto)"
env_smoke "$HELPER" set-variant auto
env_smoke "$HELPER" runtime-install >>"$T/stage0.log" 2>&1 || {
  say "FAIL: baseline runtime-install"
  exit 2
}
ORIG="$(sidecar_variant)"
SHA_BEFORE="$(staged_elfexec_sha)"
seal_listing >"$T/seal-before.txt"
SEAL_BEFORE="$(seal_fingerprint)"
[[ "$ORIG" == legacy || "$ORIG" == modern ]] || {
  say "FAIL: cannot read the staged variant ($ORIG)"
  exit 2
}
if [[ "$ORIG" == legacy ]]; then FLIP=modern; else FLIP=legacy; fi
say "original staged variant: $ORIG   flip target: $FLIP"
say "staged macapk-elfexec sha before flip: $SHA_BEFORE"

# --- flip: set-variant must write ONLY to the isolated root -------------------
say ""
say "-- flip: set-variant $FLIP (isolated root)"
env_smoke "$HELPER" set-variant "$FLIP" || {
  say "FAIL: set-variant $FLIP"
  exit 2
}
[[ "$(cat "$SUPPORT/runtime-variant")" == "$FLIP" ]] &&
  pass "set-variant wrote '$FLIP' to the isolated support dir" ||
  fail "set-variant did not write the isolated runtime-variant"
[[ "$(cat "$LIVE_SUPPORT/runtime-variant" 2>/dev/null || echo ABSENT)" == "$LIVE_VARIANT_BEFORE" ]] &&
  pass "live runtime-variant untouched ($LIVE_VARIANT_BEFORE)" ||
  fail "LIVE runtime-variant changed"

# --- launch app A then app B --------------------------------------------------
# The stub keeps a caller-redirected stderr (beginRunLog declines a regular file),
# so the redirect target below is the whole per-app log: stub lines + runtime stderr.
launch() { # <wrapper>; starts the stub windowed, prints its pid
  local app="$1"
  env_smoke "${UNSAFE_X18[@]}" "$app/Contents/MacOS/$(exe_of "$app")" >>"$T/log-$(basename "$app" .app).out" 2>&1 &
  echo $!
}
# Below macOS 26.4 the modern variant cannot preserve x18 and the runtime refuses
# to load guest code unless told otherwise. The smoke exercises the launcher's
# flip/restage/process logic, not guest execution, so it opts in for its own
# throwaway processes only (isolated HOME, never the user's apps).
UNSAFE_X18=()
OS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
OS_MINOR="$(sw_vers -productVersion | cut -d. -f2)"
if [[ "$OS_MAJOR" -lt 26 || ( "$OS_MAJOR" == 26 && "${OS_MINOR:-0}" -lt 4 ) ]]; then UNSAFE_X18=(MACAPK_ALLOW_UNSAFE_X18=1); fi
wait_marker() { # <file> <regex> <secs>
  local i
  for ((i = 0; i < $3; i++)); do
    grep -Eq "$2" "$1" 2>/dev/null && return 0
    sleep 1
  done
  return 1
}
say ""
say "-- launch #1: app A ($(basename "$APP_A"))"
PID_A="$(launch "$APP_A")"
STARTED_PIDS+=("$PID_A")
LOG_A="$T/log-$(basename "$APP_A" .app).out"
say "app A pid=$PID_A log=$LOG_A"
wait_marker "${LOG_A:-/dev/null}" '\[x18\] variant=' 150 &&
  say "app A reached the runtime ([x18] line seen)" ||
  say "WARN: app A produced no [x18] line within 150s"
STAGE_LINES_A="$(grep -c '\[runtime\] staging:' "$LOG_A" 2>/dev/null || true)"
say "app A log: '[runtime] staging:' lines = $STAGE_LINES_A"
SHA_AFTER="$(staged_elfexec_sha)"
SIDECAR_AFTER="$(sidecar_variant)"

say ""
say "-- launch #2: app B ($(basename "$APP_B"))"
kill -0 "$PID_A" 2>/dev/null && A_ALIVE_PRE=yes || A_ALIVE_PRE=no
PID_B="$(launch "$APP_B")"
STARTED_PIDS+=("$PID_B")
LOG_B="$T/log-$(basename "$APP_B" .app).out"
say "app B pid=$PID_B log=$LOG_B"
wait_marker "${LOG_B:-/dev/null}" '\[x18\] variant=' 150 &&
  say "app B reached the runtime ([x18] line seen)" ||
  say "WARN: app B produced no [x18] line within 150s"
sleep 5
STAGE_LINES_B="$(grep -c '\[runtime\] staging:' "$LOG_B" 2>/dev/null || true)"
kill -0 "$PID_A" 2>/dev/null && A_ALIVE_POST=yes || A_ALIVE_POST=no

# --- snapshot process list for (e) --------------------------------------------
say ""
say "-- processes under the temp tree"
ps -axo pid=,ppid=,command= | grep -F "$T" | grep -v "grep -F" | cut -c1-200 | tee -a "$TRANSCRIPT"
# The runtime runs as the wrapper's hidden "Contents/MacOS/.<App name>" copy (execv'd by the stub), not as a path under runtime/.
RT_PIDS="$(ps -axo pid=,command= | grep -E "$T/apps/[^ ]*/Contents/MacOS/\.|$T/.*macapk-elfexec" | grep -v 'grep -E' | awk '{print $1}')"

# --- assertions ---------------------------------------------------------------
say ""
say "== assertions =="

# (a) no seal error
SEAL_RE='seal|code signature|CSSM|invalid signature|not valid on disk|Code=-67|Code Signature Invalid'
SEAL_HITS="$(grep -Eih "$SEAL_RE" "$LOG_A" "$LOG_B" "$T"/stage0.log 2>/dev/null | grep -v 'signal handler' | head -5 || true)"
seal_listing >"$T/seal-after.txt"
SEAL_AFTER="$(seal_fingerprint)"
if [[ -z "$SEAL_HITS" && "$SEAL_BEFORE" == "$SEAL_AFTER" ]]; then
  pass "(a) no seal error in logs; both wrappers' sealed files (_CodeSignature, symlinks, stub binary) byte-identical across the flip"
else
  fail "(a) seal error: logs=[${SEAL_HITS}] fingerprint $([[ "$SEAL_BEFORE" == "$SEAL_AFTER" ]] && echo same || echo CHANGED)"
  diff "$T/seal-before.txt" "$T/seal-after.txt" | tee -a "$TRANSCRIPT"
fi

# (b) native helper replaced
if [[ "$SIDECAR_AFTER" == "$FLIP" && -n "$SHA_BEFORE" && -n "$SHA_AFTER" && "$SHA_BEFORE" != "$SHA_AFTER" ]]; then
  pass "(b) staged bin/macapk-elfexec replaced on flip ($ORIG -> $SIDECAR_AFTER): ${SHA_BEFORE:0:12} -> ${SHA_AFTER:0:12}"
else
  fail "(b) helper not replaced: sidecar=$SIDECAR_AFTER (want $FLIP) sha ${SHA_BEFORE:0:12} -> ${SHA_AFTER:0:12}"
fi

# (c) no restage on the second launch (and the first launch did restage)
if [[ "$STAGE_LINES_B" == 0 ]]; then
  pass "(c) no '[runtime] staging:' line on the second launch (first launch had $STAGE_LINES_A)"
else
  fail "(c) second launch restaged ($STAGE_LINES_B '[runtime] staging:' lines)"
fi
[[ "$STAGE_LINES_A" -ge 1 ]] &&
  pass "(c') first launch after the flip restaged exactly as expected ($STAGE_LINES_A line(s))" ||
  fail "(c') first launch after the flip did not restage"

# (d) app A survives B
if [[ "$A_ALIVE_PRE" == yes && "$A_ALIVE_POST" == yes ]]; then
  pass "(d) app A (pid $PID_A) still running after app B launched"
else
  fail "(d) app A alive before B=$A_ALIVE_PRE after B=$A_ALIVE_POST"
fi

# (e) eager [x18] line exactly once per runtime/elfexec pid
E_OK=1
E_DETAIL=""
ALL_X18="$(grep -h '\[x18\] variant=' "$LOG_A" "$LOG_B" 2>/dev/null || true)"
for p in $RT_PIDS; do
  n="$(printf '%s\n' "$ALL_X18" | grep -c "pid=$p\$" || true)"
  E_DETAIL="$E_DETAIL pid$p=$n"
  [[ "$n" == 1 ]] || E_OK=0
done
DUPS="$(printf '%s\n' "$ALL_X18" | grep -o 'pid=[0-9]*' | sort | uniq -d | tr '\n' ' ')"
[[ -z "$DUPS" ]] || {
  E_OK=0
  E_DETAIL="$E_DETAIL duplicated:[$DUPS]"
}
[[ -n "$RT_PIDS" ]] || {
  E_OK=0
  E_DETAIL="$E_DETAIL no live runtime/elfexec pid found"
}
if [[ "$E_OK" == 1 ]]; then
  pass "(e) '[x18] variant=' exactly once per runtime/elfexec pid:$E_DETAIL"
else
  fail "(e) eager [x18] line count wrong:$E_DETAIL"
fi
say "x18 lines seen:"
printf '%s\n' "$ALL_X18" | tee -a "$TRANSCRIPT"

# live tree guard
LIVE_AFTER="$(cat "$LIVE_SUPPORT/runtime-variant" 2>/dev/null || echo ABSENT)"
LIVE_STAGE_AFTER="$(shasum "$LIVE_SUPPORT/runtime/bin/macapk-elfexec" 2>/dev/null | cut -d' ' -f1)"
[[ "$LIVE_AFTER" == "$LIVE_VARIANT_BEFORE" && "$LIVE_STAGE_AFTER" == "$LIVE_STAGE_BEFORE" ]] &&
  pass "(guard) live support dir variant file and staged elfexec unchanged" ||
  fail "(guard) LIVE tree changed"

# --- restore ------------------------------------------------------------------
say ""
say "-- restore: flip back to $ORIG in the isolated root, stop only our processes"
env_smoke "$HELPER" set-variant "$ORIG" && say "set-variant $ORIG ok"
say "(temp tree and our processes removed by the exit trap)"

say ""
say "== summary: pass=$PASS_N fail=$FAIL_N =="
[[ "$FAIL_N" == 0 ]] || RC=1
say "exit code: $RC"
exit "$RC"
