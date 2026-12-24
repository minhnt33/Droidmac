#!/bin/bash
# P4-FLAGS-PANE host test: every curated flag has a description, is read by
# the runtime sources, and set-variant rewrites <supportDir>/runtime-variant
# under an isolated HOME (Paths.supportDir derives from HOME).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
JSON="$ROOT/launcher/Resources/flags-curated.json"
T="$(mktemp -d /tmp/flags-curated-test.XXXXXX)"
mkdir -p "$T/home/Library"
trap 'rm -rf "$T"' EXIT

python3 -I - "$JSON" "$ROOT" <<'PY'
import json, subprocess, sys
path, root = sys.argv[1:3]
flags = json.load(open(path))["flags"]
assert flags, "no curated flags"
bad = []
for f in flags:
    key, desc = f.get("key", ""), f.get("description", "").strip()
    if not key.startswith("MACAPK_") or not desc or not f.get("on_value"):
        bad.append(key or "<missing key>")
        continue
    src = subprocess.run(["grep", "-rlw", "--include=*.java", "--include=*.cpp", "--include=*.h",
                          "--include=*.mm", key, root + "/runtime"],
                         capture_output=True, text=True).stdout
    if not src.strip():
        bad.append(key + " (not in runtime sources)")
if len({f["key"] for f in flags}) != len(flags):
    bad.append("duplicate key")
if bad:
    sys.exit("FAIL curated flags: " + ", ".join(bad))
print("ok: %d curated flags, all described and present in sources" % len(flags))
PY

L="$ROOT/launcher"
# BuildInfo.generated.swift is gitignored (written by build_launcher.sh), so a
# clean checkout has none: compile against a stub instead.
cat >"$T/BuildInfo.generated.swift" <<'EOF'
enum BuildInfo {
    static let id = "flags-curated-test"
    static let releaseVersion: String? = nil
}
EOF
swiftc -Onone -parse-as-library -target arm64-apple-macos15.0 -framework AppKit \
  -o "$T/macapk-installhelper" "$L/InstallHelperMain.swift" "$L/InstallCore.swift" \
  "$L/BundleGenerator.swift" "$T/BuildInfo.generated.swift"

VARIANT="$T/home/Library/Application Support/Droidmac/runtime-variant"
for choice in legacy modern auto; do
  HOME="$T/home" CFFIXED_USER_HOME="$T/home" "$T/macapk-installhelper" set-variant "$choice"
  got="$(tr -d '[:space:]' <"$VARIANT")"
  [ "$got" = "$choice" ] || {
    echo "FAIL: set-variant $choice wrote '$got'" >&2
    exit 1
  }
done
if HOME="$T/home" CFFIXED_USER_HOME="$T/home" "$T/macapk-installhelper" set-variant bogus 2>/dev/null; then
  echo "FAIL: set-variant accepted bogus" >&2
  exit 1
fi
echo "ok: set-variant legacy/modern/auto rewrite runtime-variant; bogus rejected"
