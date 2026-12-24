#!/usr/bin/env bash
# Independent checks for the launcher Flags pane (P4-FLAGS-PANE), derived from
# the contract only:
#   (a) flags-curated.json is well formed and every entry is documented
#   (b) build_launcher.sh copies it into the bundle Resources
#   (c) `macapk-installhelper set-variant` rewrites <supportDir>/runtime-variant
#   (d) restage-once: needs a staged bundle + app launch -> NEEDS YOU (host gate)
#   (e) the real user's runtime-variant is never created or modified
set -u

REPO="$(cd "$(dirname "$0")/.." && pwd)"
JSON="$REPO/launcher/Resources/flags-curated.json"
BUILD="$REPO/scripts/build_launcher.sh"
FAILS=0
pass() { echo "PASS: $*"; }
fail() {
  echo "FAIL: $*"
  FAILS=$((FAILS + 1))
}

# (e) snapshot of the REAL variant file, taken before anything runs.
REAL_VARIANT="$HOME/Library/Application Support/Droidmac/runtime-variant"
if [ -e "$REAL_VARIANT" ]; then
  REAL_BEFORE="present:$(cksum <"$REAL_VARIANT")"
else
  REAL_BEFORE="absent"
fi

# ---------------------------------------------------------------- (a)
if [ ! -f "$JSON" ]; then
  fail "(a) $JSON does not exist"
else
  A_OUT="$(
    python3 -I - "$JSON" "$REPO" <<'PY'
import json, os, sys
path, repo = sys.argv[1], sys.argv[2]
errs = []
try:
    doc = json.load(open(path))
except Exception as e:
    print("ERR json does not parse: %s" % e); sys.exit(0)
flags = doc.get("flags") if isinstance(doc, dict) else doc
if not isinstance(flags, list) or not flags:
    print("ERR no flags list"); sys.exit(0)
seen = set()
for i, f in enumerate(flags):
    name = f.get("key") or f.get("name")
    if not isinstance(name, str) or not name:
        errs.append("entry %d has no name/key" % i); continue
    if name in seen: errs.append("duplicate name %s" % name)
    seen.add(name)
    d = f.get("description")
    if not isinstance(d, str) or not d.strip():
        errs.append("%s: empty description" % name)
    ov = f.get("on_value")
    if not isinstance(ov, str) or ov == "":
        errs.append("%s: missing on_value" % name)
    src = f.get("source")
    if not isinstance(src, str) or not src:
        errs.append("%s: missing source" % name); continue
    sp = os.path.join(repo, src)
    if not os.path.isfile(sp):
        errs.append("%s: source %s does not exist" % (name, src)); continue
    if name not in open(sp, errors="replace").read():
        errs.append("%s: not found in %s" % (name, src))
for e in errs: print("ERR " + e)
print("COUNT %d" % len(flags))
PY
  )"
  if printf '%s\n' "$A_OUT" | grep -q '^ERR '; then
    printf '%s\n' "$A_OUT" | grep '^ERR ' | while read -r l; do echo "FAIL: (a) ${l#ERR }"; done
    FAILS=$((FAILS + 1))
  else
    pass "(a) $(printf '%s\n' "$A_OUT" | grep '^COUNT ') curated flags: unique, described, source exists and mentions name, on_value set"
  fi
fi

# ---------------------------------------------------------------- (b)
if grep -E 'cp .*flags-curated\.json' "$BUILD" | grep -q 'RESOURCES_DIR'; then
  pass "(b) build_launcher.sh copies flags-curated.json into \$RESOURCES_DIR"
else
  fail "(b) build_launcher.sh has no copy of flags-curated.json into the bundle Resources"
fi

# ---------------------------------------------------------------- (c)
if ! command -v swiftc >/dev/null 2>&1; then
  echo "NEEDS YOU: (c) swiftc not found; set-variant CLI not exercised"
else
  W="$(mktemp -d "${TMPDIR:-/tmp}/flagspane.XXXXXX")"
  mkdir -p "$W/src" "$W/home"
  cat >"$W/src/BuildInfo.generated.swift" <<'EOF'
enum BuildInfo {
    static let id = "flags-pane-test"
    static let releaseVersion: String? = nil
}
EOF
  HELPER="$W/macapk-installhelper"
  if ! swiftc -Onone -parse-as-library -target arm64-apple-macos15.0 \
    -framework AppKit -o "$HELPER" \
    "$REPO/launcher/InstallHelperMain.swift" \
    "$REPO/launcher/InstallCore.swift" \
    "$REPO/launcher/BundleGenerator.swift" \
    "$W/src/BuildInfo.generated.swift" >"$W/build.log" 2>&1; then
    fail "(c) install helper did not compile (see build.log tail)"
    tail -5 "$W/build.log"
  else
    # Both variables: Paths.supportDir ignores HOME alone.
    VF="$W/home/Library/Application Support/Droidmac/runtime-variant"
    run() { HOME="$W/home" CFFIXED_USER_HOME="$W/home" "$HELPER" set-variant "$@" >"$W/out.log" 2>&1; }
    for v in modern legacy auto; do
      if run "$v" && [ -f "$VF" ] && [ "$(cat "$VF")" = "$v" ]; then
        pass "(c) set-variant $v writes '$v'"
      else
        fail "(c) set-variant $v: exit/content wrong (content: $(cat "$VF" 2>/dev/null))"
      fi
    done
    BEFORE="$(cat "$VF" 2>/dev/null)"
    if run bogus; then
      fail "(c) set-variant bogus exited 0"
    elif [ "$(cat "$VF" 2>/dev/null)" = "$BEFORE" ]; then
      pass "(c) set-variant bogus rejected (nonzero) and file unchanged"
    else
      fail "(c) set-variant bogus changed the file"
    fi
    if [ ! -f "$VF" ]; then
      fail "(c) runtime-variant did not land under the isolated home"
    fi
  fi
fi

# ---------------------------------------------------------------- (d)
echo "NEEDS YOU: (d) restage-once on variant change needs a bundle with a runtime payload and an app launch (RuntimeInstall.ensureStaged); not reachable from the helper CLI without launching, so not asserted here"

# ---------------------------------------------------------------- (e)
if [ -e "$REAL_VARIANT" ]; then
  REAL_AFTER="present:$(cksum <"$REAL_VARIANT")"
else
  REAL_AFTER="absent"
fi
if [ "$REAL_BEFORE" = "$REAL_AFTER" ]; then
  pass "(e) real runtime-variant unchanged ($REAL_BEFORE)"
else
  fail "(e) real runtime-variant changed: $REAL_BEFORE -> $REAL_AFTER"
fi

if [ "$FAILS" -eq 0 ]; then
  echo "ALL PASS"
  exit 0
fi
echo "$FAILS FAILED"
exit 1
