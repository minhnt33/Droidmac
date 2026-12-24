#!/usr/bin/env bash
# audit_bundle_deps.sh
#
# Self-containment auditor for a Mac.apk .app bundle. Walks every Mach-O
# file inside Contents/ (executables and dylibs), runs `otool -L` on each,
# and flags any linked dependency that is NOT one of:
#   - a macOS system path (/usr/lib/..., /System/...)
#   - @rpath/..., @loader_path/..., @executable_path/...
#   - the file's own id (for a dylib, otool -L's first line)
#
# A non-empty flagged list means the bundle depends on something outside
# itself -- Homebrew, a system JDK, MacPorts, etc -- and will fail on a
# clean Mac with none of that installed. See CLAUDE.md's "runtime freshness"
# / self-containment work (added 2026-08-14) for why this matters: a Dock
# launch does not inherit a login shell's PATH, so a bare tool-name shellout
# (the then-bundled `apktool` was the 2026-08-14 case) silently no-ops on a
# real user's machine even though it works fine from a developer's terminal.
#
# Bundle audit usage:
#   scripts/audit_bundle_deps.sh [path/to/Droidmac.app] [--sdk-map path]
# An optional SDK map contains `<relative-path-glob> <minos-max>` per line;
# unmatched files use 15.0. `AUDIT_SDK_MAP` may supply the map path.
#
# Usage:
#   scripts/audit_bundle_deps.sh [path/to/Droidmac.app] [--sdk-map path]
#
# Exit code: 0 if fully self-contained, 1 if any external dependency found.
# Always prints the full otool -L output for every Mach-O, so this doubles
# as the "before" / "after" evidence dump for a bundling change.

set -uo pipefail

APP="${1:-build/Droidmac.app}"
if [ ! -d "$APP" ]; then
  echo "ERROR: $APP not found." >&2
  exit 2
fi

echo "=== Bundle self-containment audit: $APP ==="
echo "    (generated $(date '+%Y-%m-%d %H:%M %Z'))"
echo

any_external=0
file_count=0
sdk_map="${AUDIT_SDK_MAP:-}"
if [ "${2:-}" = "--sdk-map" ]; then
  if [ -z "${3:-}" ]; then
    echo "ERROR: --sdk-map requires a file path." >&2
    exit 2
  fi
  sdk_map="$3"
elif [ -n "${2:-}" ]; then
  echo "ERROR: unexpected argument: $2" >&2
  exit 2
fi
if [ -n "$sdk_map" ] && [ ! -f "$sdk_map" ]; then
  echo "ERROR: SDK map not found: $sdk_map" >&2
  exit 2
fi

version_gt() {
  local left="$1" right="$2" lpart rpart i
  local -a lparts rparts
  IFS=. read -r -a lparts <<<"$left"
  IFS=. read -r -a rparts <<<"$right"
  for ((i = 0; i < 3; i++)); do
    lpart="${lparts[$i]:-0}"
    rpart="${rparts[$i]:-0}"
    [[ "$lpart" =~ ^[0-9]+$ && "$rpart" =~ ^[0-9]+$ ]] || return 2
    ((10#$lpart > 10#$rpart)) && return 0
    ((10#$lpart < 10#$rpart)) && return 1
  done
  return 1
}
max_for_file() {
  local rel="$1" pattern maximum
  local result="15.0"
  [ -n "$sdk_map" ] || {
    printf '%s' "$result"
    return
  }
  while read -r pattern maximum extra; do
    [ -z "${pattern:-}" ] && continue
    [[ "$pattern" = \#* ]] && continue
    if [ -z "${maximum:-}" ] || [ -n "${extra:-}" ] || ! [[ "$maximum" =~ ^[0-9]+([.][0-9]+){1,2}$ ]]; then
      echo "ERROR: malformed SDK map line: $pattern ${maximum:-}" >&2
      return 2
    fi
    if [[ "$rel" == $pattern ]]; then result="$maximum"; fi
  done <"$sdk_map"
  printf '%s' "$result"
}

# Find every regular file under Contents/ and let `file` decide if it's
# Mach-O (covers binaries with no +x bit, e.g. some dylibs, and skips
# non-Mach-O resources like jars/pngs/plists without hardcoding names).
while IFS= read -r -d '' f; do
  magic="$(file -b "$f" 2>/dev/null || true)"
  [[ "$magic" == Mach-O* ]] || continue
  file_arch="unknown"
  case "$magic" in
  *arm64*) file_arch="arm64" ;;
  *x86_64*) file_arch="x86_64" ;;
  *i386*) file_arch="i386" ;;
  esac
  file_count=$((file_count + 1))
  rel="${f#"$APP"/}"

  echo "--- $rel ---"
  if builds="$(vtool -show-build "$f" 2>&1)"; then
    :
  else
    echo "    BUILD ERROR: $builds"
    any_external=1
    builds=""
  fi
  printf '%s\n' "$builds" | awk -v default_arch="$file_arch" '
        /architecture / { arch=$0; sub(/^.*architecture /,"",arch); sub(/[^[:alnum:]_].*$/, "", arch) }
        /^[[:space:]]*minos / { minos=$2 }
        /^[[:space:]]*sdk / { sdk=$2; printf "    BUILD arch=%s minos=%s sdk=%s\n", (arch==""?default_arch:arch), (minos==""?"unknown":minos), (sdk==""?"unknown":sdk) }
    '
  max_minos="$(max_for_file "$rel")" || {
    any_external=1
    max_minos=15.0
  }
  while IFS= read -r minos; do
    [ -n "$minos" ] || continue
    if version_gt "$minos" "$max_minos"; then
      echo "    FAIL: minos $minos exceeds allowed $max_minos"
      any_external=1
    fi
  done < <(printf '%s\n' "$builds" | awk '/^[[:space:]]*minos / {print $2}')
  # Variant SDK stamps: the -legacy runtime/elfexec keep sdk 12 (x18-preserving
  # dyld behaviour); the canonical names must be linked against sdk 26.
  case "$rel" in
  Contents/Resources/macapk-runtime-legacy | Contents/bin/macapk-elfexec-legacy) want_sdk_major=12 ;;
  Contents/Resources/macapk-runtime | Contents/bin/macapk-elfexec) want_sdk_major=26 ;;
  *) want_sdk_major="" ;;
  esac
  if [ -n "$want_sdk_major" ]; then
    sdk_seen=0
    while IFS= read -r sdk; do
      [ -n "$sdk" ] || continue
      sdk_seen=1
      if [ "${sdk%%.*}" != "$want_sdk_major" ]; then
        echo "    FAIL: sdk $sdk but $rel must be sdk $want_sdk_major.x"
        any_external=1
      fi
    done < <(printf '%s\n' "$builds" | awk '/^[[:space:]]*sdk / {print $2}')
    if [ "$sdk_seen" -eq 0 ]; then
      echo "    FAIL: no sdk stamp found; $rel must be sdk $want_sdk_major.x"
      any_external=1
    fi
  fi
  otool -L "$f" 2>&1 | sed 's/^/    /'

  # otool -L prints one un-indented "<path>[ (architecture X)]:" header
  # line PER SLICE (a universal/fat binary has more than one -- e.g.
  # libMoltenVK.dylib ships x86_64 AND arm64), followed by indented
  # dependency lines. A naive `tail -n +2` only strips the FIRST header,
  # so a second slice's header gets misread as a dependency on a fat
  # binary. Dependency lines are the only ones that start with a literal
  # tab, so filter on that instead of position -- this is what actually
  # caught libMoltenVK.dylib's absolute self-reference (its LC_ID_DYLIB
  # is the same absolute path in BOTH slices' headers, which are not
  # dependency lines at all and must not be double-counted as one).
  external_for_file=""
  while IFS= read -r line; do
    path="$(echo "$line" | sed -E 's/^[[:space:]]*//; s/ \(.*\)$//')"
    [ -z "$path" ] && continue
    case "$path" in
    @rpath/* | @loader_path/* | @executable_path/*) ;;
    /usr/lib/* | /System/*) ;;
    *)
      external_for_file="${external_for_file}      EXTERNAL: ${path}\n"
      any_external=1
      ;;
    esac
  done < <(otool -L "$f" 2>/dev/null | grep -E $'^\t')

  if [ -n "$external_for_file" ]; then
    printf "%b" "$external_for_file"
  fi

  while IFS= read -r line; do
    case "$line" in
    *"/opt/homebrew"* | *"/usr/local/Cellar"* | *"/usr/local/opt"*)
      echo "    EXTERNAL RPATH: $line"
      any_external=1
      ;;
    esac
  done < <(otool -l "$f" 2>/dev/null)
done < <(find "$APP/Contents" -type f -print0)

echo
echo "=== Summary: $file_count Mach-O file(s) inspected ==="
if [ "$any_external" -eq 0 ]; then
  echo "PASS: zero non-system, non-@rpath/@loader_path/@executable_path paths found."
  exit 0
else
  echo "FAIL: external dependencies found (see EXTERNAL lines above)."
  exit 1
fi
