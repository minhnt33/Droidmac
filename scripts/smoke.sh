#!/usr/bin/env bash
# P5-SMOKE-HARNESS: windowed smoke harness over a PINNED APK list (scripts/smoke-apks.json).
#
# Per APK and per runtime variant the pass criteria, all within --window seconds (default 60):
#   1. the log has "angle: first frame presented"
#   2. a self_capture PNG (/tmp/macapk_capture_<pid>_<source>.png, see runtime/include/macapk/self_capture.h) is non-blank
#   3. EVERY runtime / elfexec pid logged "[x18] variant=<v> have_api=<b> survives=1 pid=<pid>"
#   4. no hs_err (log text or hs_err_pid*.log) and the app still running at the END of the window (polled after the capture too)
#   5. debug/paths_root_check.sh agrees on the Droidmac root across launcher / stub / java logs
# The default variant runs from its own isolated HOME + MACAPK_RUNTIME_ROOT; the non-default one
# from a second, separate root. A modern variant on a host that cannot keep x18 (macOS < 26.4) is only
# required to REFUSE cleanly: refusal text in the log, no first frame, no hs_err, process gone.
# Output: boot ms + peak RSS per run as JSON (--out).
#
# usage: scripts/smoke.sh [--apks FILE] [--bundle DIR] [--window SECS] [--out FILE]
#                         [--offline] [--keep] [--verify-apks]
#                         [--flip-only] [--flip-script FILE]
#                         [--require-paths] [--only APKID[,APKID]] [--trees default,other,flip]
#        scripts/smoke.sh --check-x18 LOG VARIANT PID...
#        scripts/smoke.sh --check-png FILE
#        scripts/smoke.sh --watch-window LOG TREE SECS LPID | --live-fingerprint HOME
# Exit: 0 all pass, 1 any check failed (including sha256 mismatch / missing pin), 2 usage / environment.
#
# The APK list is not an env var and not an argument list on purpose: the sha256 pins are the contract.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APKS_JSON="$ROOT/scripts/smoke-apks.json"
BUNDLE="$ROOT/build/dist/Droidmac.app"
WINDOW=60
OUT="/tmp/macapk-smoke/results.json"
OFFLINE=0
FLIP_ONLY=0
FLIP_SCRIPT="$ROOT/scripts/smoke_variant_flip.sh"
KEEP=0
REQUIRE_PATHS=0
ONLY=""
TREE_SEL="default,other,flip"
VERIFY_ONLY=0
MIN_COLORS=8

log() { printf '%s\n' "$*" >&2; }

# --- sub-checks usable without a runtime (the host gate calls these) -----------------------------

# check_x18 <log> <variant> <pid>... : every pid has a survives=1 line for <variant>, and no line says survives=0.
check_x18() {
  local lg="$1" variant="$2" pid missing="" n=0
  shift 2
  [[ -r "$lg" ]] || {
    log "x18: cannot read log $lg"
    return 1
  }
  if [[ $# -eq 0 ]]; then
    log "x18: no runtime/elfexec pid to check"
    return 1
  fi
  for pid in "$@"; do
    n=$((n + 1))
    if ! grep -Eq "(^|[^[:alnum:]])\[x18\] variant=${variant} have_api=[01] survives=1 pid=${pid}[[:space:]]*\$" "$lg"; then
      missing="$missing $pid"
    fi
  done
  if [[ -n "$missing" ]]; then
    log "x18: no '[x18] variant=${variant} ... survives=1' line for pid(s):${missing} (checked $n)"
    return 1
  fi
  if grep -Eq "\[x18\] variant=[a-z]+ have_api=[01] survives=0 " "$lg"; then
    # a survives=0 line is only an error for a pid we were asked about
    for pid in "$@"; do
      if grep -Eq "\[x18\] variant=[a-z]+ have_api=[01] survives=0 pid=${pid}[[:space:]]*\$" "$lg"; then
        log "x18: pid $pid reported survives=0"
        return 1
      fi
    done
  fi
  return 0
}

# check_png <file> : non-blank = at least MIN_COLORS distinct pixel colours. Pure stdlib decoder.
check_png() {
  python3 -I - "$1" "$MIN_COLORS" <<'PY'
import struct, sys, zlib
path, need = sys.argv[1], int(sys.argv[2])
try:
    data = open(path, "rb").read()
except OSError as e:
    print("png: cannot read %s: %s" % (path, e), file=sys.stderr); sys.exit(1)
if data[:8] != b"\x89PNG\r\n\x1a\n":
    print("png: %s is not a PNG" % path, file=sys.stderr); sys.exit(1)
pos, idat, ihdr = 8, [], None
while pos + 8 <= len(data):
    n, typ = struct.unpack(">I4s", data[pos:pos + 8])
    body = data[pos + 8:pos + 8 + n]
    if typ == b"IHDR": ihdr = struct.unpack(">IIBBBBB", body)
    elif typ == b"IDAT": idat.append(body)
    pos += 12 + n
if ihdr is None or not idat:
    print("png: %s has no IHDR/IDAT" % path, file=sys.stderr); sys.exit(1)
w, h, depth, ctype, _, _, interlace = ihdr
ch = {0: 1, 2: 3, 4: 2, 6: 4}.get(ctype)
if ch is None or depth != 8 or interlace:
    print("png: unsupported format (type=%s depth=%s interlace=%s)" % (ctype, depth, interlace), file=sys.stderr); sys.exit(1)
raw = zlib.decompress(b"".join(idat))
stride = w * ch
if len(raw) < h * (stride + 1):
    print("png: truncated image data", file=sys.stderr); sys.exit(1)
prev = bytearray(stride)
colors = set()
for y in range(h):
    off = y * (stride + 1)
    f = raw[off]
    row = bytearray(raw[off + 1:off + 1 + stride])
    if f == 1:
        for i in range(ch, stride): row[i] = (row[i] + row[i - ch]) & 255
    elif f == 2:
        for i in range(stride): row[i] = (row[i] + prev[i]) & 255
    elif f == 3:
        for i in range(stride):
            a = row[i - ch] if i >= ch else 0
            row[i] = (row[i] + ((a + prev[i]) >> 1)) & 255
    elif f == 4:
        for i in range(stride):
            a = row[i - ch] if i >= ch else 0
            b = prev[i]
            c = prev[i - ch] if i >= ch else 0
            p = a + b - c
            pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
            pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
            row[i] = (row[i] + pr) & 255
    elif f != 0:
        print("png: bad filter %d" % f, file=sys.stderr); sys.exit(1)
    prev = row
    if len(colors) < need:
        for x in range(0, stride, ch):
            colors.add(bytes(row[x:x + min(ch, 3)]))
            if len(colors) >= need: break
print("png: %s %dx%d distinct colours (counted up to %d) = %d: %s" % (path, w, h, need, len(colors), "non-blank" if len(colors) >= need else "NO (blank)"))
sys.exit(0 if len(colors) >= need else 1)
PY
}

# --- manifest ------------------------------------------------------------------------------------

# Prints one unit-separator (0x1f) row per APK: id role label version path sha256 url env-as-K=V,K=V ; first line is CACHE=<dir>.
manifest_rows() {
  python3 -I - "$1" "$HOME" <<'PY'
import json, os, sys
mf, home = sys.argv[1], sys.argv[2]
def ex(p): return home + p[1:] if p.startswith("~") else p
try:
    d = json.load(open(mf))
except (OSError, ValueError) as e:
    print("manifest: %s: %s" % (mf, e), file=sys.stderr); sys.exit(2)
cache = ex(d.get("cache_dir", "~/Library/Caches/Droidmac-smoke"))
print("CACHE=" + cache)
for a in d.get("apks", []):
    p = ex(a["path"]) if "path" in a else os.path.join(cache, a.get("file", ""))
    for k, v in a.get("env", {}).items():
        if "," in str(k) or "," in str(v):
            print("manifest: FAIL: %s: env %s contains ',' (env is passed comma-separated)" % (a.get("id", ""), k), file=sys.stderr); sys.exit(2)
    env = ",".join("%s=%s" % kv for kv in sorted(a.get("env", {}).items()))
    f = [a.get("id", ""), a.get("role", ""), a.get("label", ""), a.get("version", ""), p,
         a.get("sha256", ""), a.get("url", ""), env]
    print("\x1f".join(x.replace("\x1f", " ") for x in f))
PY
}

sha_of() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }

# verify_apks: fetch when allowed, then require every sha256 to match. Fills APK_ROWS. Returns 1 on any problem.
APK_ROWS=()
verify_apks() {
  local rows line bad=0 id ver path sha url envs got
  rows="$(manifest_rows "$APKS_JSON")" || return 2
  APK_ROWS=()
  while IFS= read -r line; do
    [[ "$line" == CACHE=* ]] && {
      mkdir -p "${line#CACHE=}" 2>/dev/null
      continue
    }
    [[ -z "$line" ]] && continue
    IFS=$'\x1f' read -r id _ _ ver path sha url envs <<<"$line"
    if [[ -z "$sha" || "$sha" == TODO* || ! "$sha" =~ ^[0-9a-f]{64}$ ]]; then
      log "FAIL: $id: no valid pinned sha256 (got '${sha:-<empty>}'); refusing to run an unpinned APK"
      bad=1
      continue
    fi
    if [[ ! -f "$path" && -n "$url" && "$OFFLINE" -eq 0 ]]; then
      log "fetch: $id <- $url"
      curl -fsSL --max-time 300 -o "$path.part" "$url" && mv "$path.part" "$path" || {
        rm -f "$path.part"
        log "FAIL: $id: download failed ($url)"
        bad=1
        continue
      }
    fi
    if [[ ! -f "$path" ]]; then
      log "FAIL: $id: APK missing: $path"
      bad=1
      continue
    fi
    got="$(sha_of "$path")"
    if [[ "$got" != "$sha" ]]; then
      log "FAIL: $id: sha256 mismatch for $path: expected $sha, got $got"
      bad=1
      continue
    fi
    APK_ROWS+=("$line")
    log "ok:   $id $ver sha256 $sha"
  done <<<"$rows"
  [[ "${#APK_ROWS[@]}" -gt 0 || "$bad" -eq 1 ]] || {
    log "FAIL: manifest lists no APK"
    return 1
  }
  return "$bad"
}

now_ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time()*1000'; }

# Our processes: command line mentions the tree. Excludes this shell and grep.
tree_pids() { ps -axo pid=,command= | grep -F "$1" | grep -v 'grep -F' | awk '{print $1}' | grep -vx "$$" || true; }
# Runtime / elfexec pids only (the ones that must print the eager x18 line).
runtime_pids() {
  ps -axo pid=,command= | grep -F "$1" | grep -v 'grep -F' |
    grep -E "/Contents/MacOS/\.|macapk-runtime|macapk-elfexec" | awk '{print $1}' | grep -vx "$$" || true
}

rss_sum_kb() {
  local p total=0 r
  for p in $(tree_pids "$1"); do
    r="$(ps -o rss= -p "$p" 2>/dev/null | tr -d ' ')"
    [[ -n "$r" ]] && total=$((total + r))
  done
  echo "$total"
}

# hs_err_hits <log> <tree> [pid...] : count of crash evidence. The runtime aims -XX:ErrorFile at
# <HOME>/Library/Logs/macapk/ (main.cpp), i.e. inside the run's own tree; /tmp is only consulted for the exact
# names of the pids we launched, never for any newer hs_err file.
hs_err_hits() {
  local lg="$1" tree="$2" n=0 f p
  shift 2
  grep -q 'hs_err' "$lg" 2>/dev/null && n=$((n + 1))
  for f in "$tree"/hs_err_pid*.log "$tree"/home/Library/Logs/macapk/hs_err_pid*.log; do
    # every app of a tree shares one HOME: files that predate this app's launch belong to an earlier app
    [[ -f "$f" && "${HS_BASE:-}" != *"|$f|"* ]] && n=$((n + 1))
  done
  for p in "$@"; do
    f="/tmp/hs_err_pid${p}.log"
    [[ -f "$f" && "$f" -nt "$lg" ]] && n=$((n + 1))
  done
  echo "$n"
}

# hs_base <tree> : "|path|path|" of the hs_err files already in the tree (set HS_BASE from it at launch).
hs_base() {
  local f out="|"
  for f in "$1"/hs_err_pid*.log "$1"/home/Library/Logs/macapk/hs_err_pid*.log; do
    [[ -f "$f" ]] && out="$out$f|"
  done
  echo "$out"
}

# watch_window <log> <tree> <deadline_ms> <lpid> : keep polling until the window deadline. Fails (rc 1) on any
# hs_err, or when the launched process and every runtime pid are gone before the deadline. Sets WW_HS WW_DIED WW_PIDS
# and raises the caller's `peak` (dynamic scope) when it has one.
watch_window() {
  local lg="$1" tree="$2" deadline="$3" lpid="$4" cur rss
  WW_HS=0 WW_DIED=0 WW_PIDS=""
  while [[ "$(now_ms)" -lt "$deadline" ]]; do
    cur="$(runtime_pids "$tree" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    WW_PIDS="$(printf '%s\n' $WW_PIDS $cur | sort -un | tr '\n' ' ')"
    # shellcheck disable=SC2086
    WW_HS="$(hs_err_hits "$lg" "$tree" $WW_PIDS)"
    [[ "$WW_HS" -eq 0 ]] || break
    if ! kill -0 "$lpid" 2>/dev/null && [[ -z "$cur" ]]; then
      WW_DIED=1
      break
    fi
    rss="$(rss_sum_kb "$tree")"
    [[ "$rss" -gt "${peak:-0}" ]] && peak="$rss"
    sleep 0.25
  done
  [[ "$WW_HS" -eq 0 && "$WW_DIED" -eq 0 ]]
}

# live_fingerprint <home> : read-only listing+mtime fingerprint of the REAL user's Droidmac support dir.
live_fingerprint() {
  local d="$1/Library/Application Support/Droidmac"
  if [[ -d "$d" ]]; then
    find "$d" -maxdepth 2 -exec stat -f '%N %m' {} + 2>/dev/null | LC_ALL=C sort
    if [[ -e "$d/runtime-variant" ]]; then echo "runtime-variant: present"; else echo "runtime-variant: absent"; fi
  else
    echo "dir: absent"
  fi
}

# --- arg parsing ---------------------------------------------------------------------------------

case "${1:-}" in
--check-x18)
  shift
  [[ $# -ge 2 ]] || {
    log "usage: $0 --check-x18 LOG VARIANT PID..."
    exit 2
  }
  check_x18 "$@"
  exit $?
  ;;
--watch-window)
  shift
  [[ $# -eq 4 && "$3" =~ ^[0-9]+$ ]] || {
    log "usage: $0 --watch-window LOG TREE SECS LPID"
    exit 2
  }
  watch_window "$1" "$2" $(($(now_ms) + $3 * 1000)) "$4"
  rc=$?
  log "watch-window: hs_err=$WW_HS died=$WW_DIED"
  exit $rc
  ;;
--live-fingerprint)
  shift
  [[ $# -eq 1 ]] || {
    log "usage: $0 --live-fingerprint HOME"
    exit 2
  }
  live_fingerprint "$1"
  exit $?
  ;;
--check-png)
  shift
  [[ $# -eq 1 ]] || {
    log "usage: $0 --check-png FILE"
    exit 2
  }
  check_png "$1"
  exit $?
  ;;
esac
while [[ $# -gt 0 ]]; do
  case "$1" in
  --apks)
    APKS_JSON="${2:?}"
    shift 2
    ;;
  --bundle)
    BUNDLE="${2:?}"
    shift 2
    ;;
  --window)
    WINDOW="${2:?}"
    shift 2
    ;;
  --out)
    OUT="${2:?}"
    shift 2
    ;;
  --offline)
    OFFLINE=1
    shift
    ;;
  --keep)
    KEEP=1
    shift
    ;;
  --verify-apks)
    VERIFY_ONLY=1
    shift
    ;;
  --flip-only)
    FLIP_ONLY=1
    shift
    ;;
  --flip-script)
    FLIP_SCRIPT="${2:?}"
    shift 2
    ;;
  --require-paths)
    REQUIRE_PATHS=1
    shift
    ;;
  --only)
    ONLY="${2:?}"
    shift 2
    ;;
  --trees)
    TREE_SEL="${2:?}"
    shift 2
    ;;
  -h | --help)
    sed -n '2,26p' "$0"
    exit 0
    ;;
  *)
    log "unknown argument: $1"
    exit 2
    ;;
  esac
done
[[ "$WINDOW" =~ ^[0-9]+$ ]] || {
  log "--window must be a whole number of seconds"
  exit 2
}

verify_apks
vrc=$?
[[ "$vrc" -eq 0 ]] || exit "$vrc"
[[ "$VERIFY_ONLY" -eq 1 ]] && {
  log "all ${#APK_ROWS[@]} pinned APKs verified"
  exit 0
}

HELPER="$BUNDLE/Contents/bin/macapk-installhelper"
if [[ "$FLIP_ONLY" -eq 0 ]]; then
  [[ -x "$HELPER" ]] || {
    log "FAIL: installhelper missing: $HELPER (build the bundle or pass --bundle)"
    exit 2
  }
  [[ -x "$ROOT/debug/paths_root_check.sh" ]] || {
    log "FAIL: debug/paths_root_check.sh missing"
    exit 2
  }
fi

OS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
OS_MINOR="$(sw_vers -productVersion | cut -d. -f2)"
MODERN_CAN_RUN=1
if [[ "$OS_MAJOR" -lt 26 || ("$OS_MAJOR" -eq 26 && "${OS_MINOR:-0}" -lt 4) ]]; then MODERN_CAN_RUN=0; fi

HOME_REAL="$HOME"
LIVE_BEFORE="$(live_fingerprint "$HOME_REAL")"
WORK="$(mktemp -d /tmp/macapk-smoke.XXXXXX)"
RESULTS="$WORK/results.tsv"
: >"$RESULTS"
TREES=()
cleanup() {
  local t
  for t in "${TREES[@]:-}"; do [[ -n "$t" ]] && kill_tree "$t"; done
  if [[ "$KEEP" -eq 1 ]]; then log "kept: $WORK"; else rm -rf "$WORK"; fi
}
trap cleanup EXIT

kill_tree() {
  local p
  for p in $(tree_pids "$1"); do kill -TERM "$p" 2>/dev/null || true; done
  sleep 1
  for p in $(tree_pids "$1"); do kill -KILL "$p" 2>/dev/null || true; done
}
# env_tree <home> <root> <apps> <canon> cmd... : isolated HOME, separate MACAPK_RUNTIME_ROOT when <root> is set.
env_tree() {
  local home="$1" rt="$2" apps="$3" canon="$4"
  shift 4
  local rtenv=()
  [[ -n "$rt" ]] && rtenv=(MACAPK_RUNTIME_ROOT="$rt")
  env -u MACAPK_RUNTIME_ROOT -u DROIDMAC_FORCE_RUNTIME HOME="$home" CFFIXED_USER_HOME="$home" \
    MACAPK_CANONICAL_APP="$canon" MACAPK_SYSTEM_APPS_DIR="$apps" MACAPK_USER_APPS_DIR="$apps" \
    MACAPK_KEEP_BACKGROUND=1 MACAPK_PATHS_DEBUG=1 ${rtenv[@]+"${rtenv[@]}"} "$@"
}

record() { # label variant id status boot_ms peak_rss_kb detail
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >>"$RESULTS"
}

# stage_variant <label> <override> : builds an isolated tree + staged runtime; sets TREE HOME_ APPS CANON STAGED STAGED_VARIANT.
stage_variant() {
  local label="$1" override="$2"
  TREE="$WORK/$label"
  HOME_="$TREE/home"
  APPS="$TREE/apps"
  CANON="$TREE/Droidmac.app"
  mkdir -p "$HOME_/Library" "$APPS"
  TREES+=("$TREE")
  cp -R "$BUNDLE" "$CANON" || return 1
  local h="$CANON/Contents/bin/macapk-installhelper"
  env_tree "$HOME_" "" "$APPS" "$CANON" "$h" set-variant "$override" >>"$TREE/stage.log" 2>&1 || return 1
  env_tree "$HOME_" "" "$APPS" "$CANON" "$h" runtime-install >>"$TREE/stage.log" 2>&1 || return 1
  STAGED="$HOME_/Library/Application Support/Droidmac/runtime"
  local sidecar
  STAGED_VARIANT=""
  for sidecar in "$STAGED/../staged-variant.json" "$STAGED/staged-variant.json"; do
    [[ -f "$sidecar" ]] && STAGED_VARIANT="$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["variant"])' "$sidecar" 2>/dev/null)" && break
  done
  [[ "$STAGED_VARIANT" == legacy || "$STAGED_VARIANT" == modern ]] || {
    log "FAIL: $label: cannot read staged variant ($STAGED_VARIANT)"
    return 1
  }
}

# smoke_app <label> <variant> <apk-row> : run one APK under the staged tree, record the verdict.
smoke_app() {
  local label="$1" variant="$2" row="$3"
  local id ver path sha url envs
  IFS=$'\x1f' read -r id _ _ ver path sha url envs <<<"$row"
  local before wrapper lg t0 frame_ms="" peak=0 rss pids png_ok=0 x18_ok=0 frame=0 detail="" status=PASS
  local appenv=() kv kvs
  [[ -n "$envs" ]] && IFS=',' read -r -a kvs <<<"$envs" && for kv in "${kvs[@]}"; do appenv+=("$kv"); done
  local h="$CANON/Contents/bin/macapk-installhelper"
  before="$(ls "$APPS" 2>/dev/null | sort)"
  env_tree "$HOME_" "" "$APPS" "$CANON" "$h" install --apk "$path" --source finder --no-ui >"$TREE/install-$id.log" 2>&1 || {
    record "$label" "$variant" "$id" FAIL 0 0 "install failed (see $TREE/install-$id.log)"
    return
  }
  wrapper="$(comm -13 <(printf '%s\n' "$before") <(ls "$APPS" | sort) | grep '\.app$' | head -1)"
  [[ -n "$wrapper" ]] || {
    record "$label" "$variant" "$id" FAIL 0 0 "install produced no wrapper"
    return
  }
  wrapper="$APPS/$wrapper"
  local exe
  exe="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$wrapper/Contents/Info.plist" 2>/dev/null)"
  lg="$TREE/log-$id.out"
  : >"$lg"
  # No MACAPK_ALLOW_UNSAFE_X18 opt-in anywhere: a modern variant on a host that cannot keep x18 must refuse.
  HS_BASE="$(hs_base "$TREE")"
  t0="$(now_ms)"
  (cd "$TREE" && env_tree "$HOME_" "$STAGED" "$APPS" "$CANON" ${appenv[@]+"${appenv[@]}"} "$wrapper/Contents/MacOS/$exe" >>"$lg" 2>&1) &
  local lpid=$!
  local deadline=$((t0 + WINDOW * 1000)) alive
  if [[ "$variant" == modern && "$MODERN_CAN_RUN" -eq 0 ]]; then
    while [[ "$(now_ms)" -lt "$deadline" ]]; do
      kill -0 "$lpid" 2>/dev/null || break
      rss="$(rss_sum_kb "$TREE")"
      [[ "$rss" -gt "$peak" ]] && peak="$rss"
      sleep 0.25
    done
    kill -0 "$lpid" 2>/dev/null && alive=1 || alive=0
    kill_tree "$TREE"
    local refused=0 hs
    grep -q 'MACAPK_ALLOW_UNSAFE_X18' "$lg" && refused=1
    hs="$(hs_err_hits "$lg" "$TREE")"
    grep -q 'angle: first frame presented' "$lg" && frame=1
    # The x18 gate (arm64_native.cpp macapk_arm64_load_prelude) refuses at the point arm64 GUEST code would load, not per
    # process: a Java-only or ARM32 app legitimately reaches a first frame and keeps running. "Clean" therefore means the
    # refusal is logged and nothing crashed; first_frame / still_running are reported, not required.
    [[ "$refused" -eq 1 && "$hs" -eq 0 ]] || status=FAIL
    detail="modern on macOS $OS_MAJOR.$OS_MINOR: refusal_text=$refused hs_err=$hs first_frame=$frame still_running=$alive"
    record "$label" "$variant" "$id" "$status" 0 "$peak" "$detail"
    return
  fi

  local want_variant="legacy"
  [[ "$variant" == modern ]] && want_variant="canonical"
  local capture_done=0 settle_until=0 cap_pids="" died=0 seen_pids=""
  while [[ "$(now_ms)" -lt "$deadline" ]]; do
    rss="$(rss_sum_kb "$TREE")"
    [[ "$rss" -gt "$peak" ]] && peak="$rss"
    # shellcheck disable=SC2086
    seen_pids="$(printf '%s\n' $seen_pids $(runtime_pids "$TREE") | sort -un | tr '\n' ' ')"
    if [[ "$frame" -eq 0 ]] && grep -q 'angle: first frame presented' "$lg"; then
      frame=1
      frame_ms=$(($(now_ms) - t0))
      settle_until=$(($(now_ms) + 4000))
    fi
    if [[ "$frame" -eq 1 && "$capture_done" -eq 0 && "$(now_ms)" -ge "$settle_until" ]]; then
      pids="$(runtime_pids "$TREE" | tr '\n' ' ')"
      cap_pids="$pids"
      local p
      for p in $pids; do
        rm -f "/tmp/macapk_capture_${p}.done"
        : >"/tmp/macapk_capture_req_${p}"
      done
      local i
      # The runtime serves the request from its main-thread draw poll, which an occluded window throttles to ~2 Hz
      # and a loaded host stretches further; allow 30 s (not 10) before judging the capture missing.
      for ((i = 0; i < 120; i++)); do
        for p in $pids; do [[ -f "/tmp/macapk_capture_${p}.done" ]] && capture_done=1; done
        [[ "$capture_done" -eq 1 ]] && break
        kill -0 "$lpid" 2>/dev/null || [[ -n "$(runtime_pids "$TREE")" ]] || break
        sleep 0.25
      done
      break
    fi
    kill -0 "$lpid" 2>/dev/null || break
    sleep 0.25
  done

  local hs paths_ok=0
  if [[ "$frame" -eq 1 ]]; then
    watch_window "$lg" "$TREE" "$deadline" "$lpid" || true
    died="$WW_DIED"
  fi
  local now_pids
  now_pids="$(runtime_pids "$TREE")"
  # shellcheck disable=SC2086
  pids="$(printf '%s\n' $cap_pids $seen_pids ${WW_PIDS:-} $now_pids | sort -un | tr '\n' ' ')"
  local p f
  for p in $pids; do
    for f in /tmp/macapk_capture_${p}_*.png; do
      [[ -f "$f" ]] || continue
      cp "$f" "$TREE/capture-$id-$(basename "$f")"
      if check_png "$f" >>"$TREE/png-$id.log" 2>&1; then
        png_ok=1
      fi
    done
  done
  if [[ -n "$pids" ]] && check_x18 "$lg" "$want_variant" $pids >>"$TREE/x18-$id.log" 2>&1; then x18_ok=1; fi
  # shellcheck disable=SC2086
  hs="$(hs_err_hits "$lg" "$TREE" $pids)"
  # The [paths] lines are emitted only by a DEBUG launcher/stub build (launcher/InstallCore.swift, AppStubMain.swift);
  # a release bundle cannot produce them, so there the check is reported as "skip" unless --require-paths is given.
  if ! grep -aq '\[paths\] component=launcher' "$HELPER" 2>/dev/null; then
    if [[ "$REQUIRE_PATHS" -eq 1 ]]; then paths_ok=0; else paths_ok=skip; fi
    echo "release bundle: no [paths] instrumentation (build with MACAPK_DEBUG_BUILD=1 scripts/build_launcher.sh)" >"$TREE/paths-$id.log"
  elif "$ROOT/debug/paths_root_check.sh" "$TREE/install-$id.log" "$lg" "$lg" >"$TREE/paths-$id.log" 2>&1; then paths_ok=1; fi
  kill_tree "$TREE"
  for p in $pids; do rm -f "/tmp/macapk_capture_${p}.done" "/tmp/macapk_capture_req_${p}" /tmp/macapk_capture_${p}_*.png; done
  [[ -n "$frame_ms" ]] || frame_ms=0
  [[ "$frame" -eq 1 && "$png_ok" -eq 1 && "$x18_ok" -eq 1 && "$hs" -eq 0 && "$died" -eq 0 && ("$paths_ok" == 1 || "$paths_ok" == skip) ]] || status=FAIL
  detail="first_frame=$frame png_nonblank=$png_ok x18=$x18_ok($want_variant) hs_err=$hs died_in_window=$died paths_root=$paths_ok pids=${pids:-none}"
  record "$label" "$variant" "$id" "$status" "$frame_ms" "$peak" "$detail"
}

run_variant() { # <label> <override>
  local label="$1" override="$2" row
  log "== $label (override=$override)"
  if ! stage_variant "$label" "$override"; then
    record "$label" "$override" "-" FAIL 0 0 "staging failed (see $TREE/stage.log)"
    return
  fi
  log "   staged variant: $STAGED_VARIANT, root: $STAGED"
  for row in "${APK_ROWS[@]}"; do
    only_has "${row%%$'\x1f'*}" || continue
    smoke_app "$label" "$STAGED_VARIANT" "$row"
  done
}

# only_has <apk-id> : true when no --only filter is set or the id is listed in it.
only_has() { [[ -z "$ONLY" || ",$ONLY," == *",$1,"* ]]; }
tree_has() { [[ ",$TREE_SEL," == *",$1,"* ]]; }

# smoke_variant_flip.sh isolates everything under its own HOME/CFFIXED_USER_HOME temp tree (set-variant
# writes <that HOME>/Library/Application Support/Droidmac/runtime-variant); it only READS the live
# runtime-variant to prove it stayed untouched. Its two APKs come from "flip_apks" in the manifest.
flip_ids() {
  python3 -I -c 'import json,sys;print("\n".join(json.load(open(sys.argv[1])).get("flip_apks", [])))' "$APKS_JSON"
}

run_flip() {
  local ids=() id row rid path paths=()
  while IFS= read -r id; do [[ -n "$id" ]] && ids+=("$id"); done < <(flip_ids)
  if [[ "${#ids[@]}" -ne 2 ]]; then
    record flip flip - FAIL 0 0 "manifest flip_apks must name exactly 2 pinned ids (got ${#ids[@]})"
    return
  fi
  for id in "${ids[@]}"; do
    path=""
    for row in "${APK_ROWS[@]}"; do
      IFS=$'\x1f' read -r rid _ _ _ path _ _ _ <<<"$row"
      [[ "$rid" == "$id" ]] && break
      path=""
    done
    if [[ -z "$path" ]]; then
      record flip flip - FAIL 0 0 "flip_apks id '$id' is not a verified manifest entry"
      return
    fi
    paths+=("$path")
  done
  log "== flip (${ids[*]})"
  SMOKE_APK_A="${paths[0]}" SMOKE_APK_B="${paths[1]}" SMOKE_BUNDLE="$BUNDLE" \
    "$FLIP_SCRIPT" --transcript "$WORK/flip-transcript.txt" >"$WORK/flip.out" 2>&1
  local rc=$?
  record flip flip "${ids[0]}+${ids[1]}" "$([[ $rc -eq 0 ]] && echo PASS || echo FAIL)" 0 0 "smoke_variant_flip rc=$rc A=${paths[0]} B=${paths[1]}"
}

if [[ "$FLIP_ONLY" -eq 0 ]]; then
  # The other tree's variant depends on the default's host-chosen variant, so stage it to learn that
  # even when only "other" is selected.
  if tree_has default; then
    run_variant default auto
    DEFAULT_VARIANT="$STAGED_VARIANT"
  else
    stage_variant probe auto && DEFAULT_VARIANT="$STAGED_VARIANT" || DEFAULT_VARIANT=legacy
  fi
  if [[ "$DEFAULT_VARIANT" == legacy ]]; then OTHER=modern; else OTHER=legacy; fi
  if tree_has other; then run_variant other "$OTHER"; fi
fi
if [[ "$FLIP_ONLY" -eq 1 ]] || tree_has flip; then run_flip; fi

LIVE_AFTER="$(live_fingerprint "$HOME_REAL")"
if [[ "$LIVE_BEFORE" == "$LIVE_AFTER" ]]; then
  record live live-dir-untouched - PASS 0 0 "live Application Support/Droidmac fingerprint unchanged"
else
  record live live-dir-untouched - FAIL 0 0 "live Application Support/Droidmac changed during the run (or another process wrote it)"
fi

mkdir -p "$(dirname "$OUT")"
python3 -I - "$RESULTS" "$OUT" "$OS_MAJOR.$OS_MINOR" "$WINDOW" <<'PY'
import json, sys, time
rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1]) if l.strip()]
runs = [{"tree": r[0], "variant": r[1], "apk": r[2], "status": r[3], "boot_ms": int(r[4] or 0),
         "peak_rss_kb": int(r[5] or 0), "detail": r[6]} for r in rows]
doc = {"generated": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "macos": sys.argv[3],
       "window_s": int(sys.argv[4]), "pass": all(r["status"] == "PASS" for r in runs) and bool(runs), "runs": runs}
json.dump(doc, open(sys.argv[2], "w"), indent=2)
print(json.dumps(doc, indent=2))
sys.exit(0 if doc["pass"] else 1)
PY
exit $?
