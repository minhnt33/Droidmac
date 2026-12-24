#!/bin/bash
# P4-PRESETS-JSON independent host gate (AC-31), derived from the contract:
# both UIs list identical presets; editing the JSON changes both; malformed or
# missing JSON falls back to the built-in list on both; the build bundles the JSON.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
json="$root/launcher/Resources/phone-presets.json"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/indep.XXXX)"
pass=0
fail() {
  echo "FAIL: $*" >&2
  exit 1
}
ok() {
  pass=$((pass + 1))
  echo "ok: $*"
}

[ -f "$json" ] || fail "shared JSON missing: launcher/Resources/phone-presets.json"
clang++ -std=c++17 -I"$root/runtime/include" -o "$out/cxx" "$here/ind_cxx.cpp"

{
  echo "import Foundation"
  awk '/BEGIN PHONE-PRESETS/{f=1;next} /END PHONE-PRESETS/{f=0} f' "$root/launcher/MacApkLauncherApp.swift"
} >"$out/loader.swift"
grep -q 'PhonePreset' "$out/loader.swift" || fail "PHONE-PRESETS markers not found"
cp "$here/ind_main.swift" "$out/main.swift"
swiftc -Onone -o "$out/sw" "$out/main.swift" "$out/loader.swift"

# Third-party oracle: Python reads the JSON; expected = entries in file order.
expect() {
  python3 -I -c '
import json,sys
for p in json.load(open(sys.argv[1]))["presets"]:
    print("%s|%d|%d|%s" % (p["id"], p["width"], p["height"], p["label"]))' "$1"
}
both() { # both <label> <json> : C++ == Swift
  "$out/cxx" "$2" >"$out/c.txt"
  "$out/sw" "$2" >"$out/s.txt" 2>/dev/null
  diff -u "$out/c.txt" "$out/s.txt" || fail "$1: C++ and Swift lists differ"
}

# 1. shipped JSON: identical ordered lists, equal to the file's own contents.
both "shipped" "$json"
expect "$json" >"$out/e.txt"
[ -s "$out/e.txt" ] || fail "shipped JSON has no presets"
diff -u "$out/e.txt" "$out/c.txt" || fail "parsers disagree with the JSON file contents"
ok "shipped JSON: both parsers give the file's ordered list ($(wc -l <"$out/c.txt" | tr -d ' ') presets)"

# 2. edited copy: add one, rename one; both reflect it identically.
python3 -I -c '
import json,sys
d=json.load(open(sys.argv[1])); d["presets"][1]["label"]="Renamed Preset"
d["presets"].append({"id":"777x999","label":"Added Preset","width":777,"height":999})
json.dump(d,open(sys.argv[2],"w"))' "$json" "$out/edit.json"
both "edited" "$out/edit.json"
expect "$out/edit.json" >"$out/e2.txt"
diff -u "$out/e2.txt" "$out/c.txt" || fail "edited list does not match edited JSON"
grep -q '|Renamed Preset$' "$out/c.txt" || fail "rename not reflected"
grep -q '^777x999|777|999|Added Preset$' "$out/c.txt" || fail "added preset not reflected"
if cmp -s "$out/e.txt" "$out/c.txt"; then fail "edit did not change the list"; fi
ok "edited JSON changes both UIs identically"

# 3. malformed / missing -> built-in on both, and the built-ins agree.
"$out/cxx" --builtin >"$out/cb.txt"
"$out/sw" --builtin >"$out/sb.txt"
diff -u "$out/cb.txt" "$out/sb.txt" || fail "built-in lists differ between C++ and Swift"
[ -s "$out/cb.txt" ] || fail "built-in list empty"
printf '{ "presets": [ ' >"$out/broken.json"
for f in broken.json missing.json; do
  both "fallback $f" "$out/$f"
  diff -u "$out/cb.txt" "$out/c.txt" || fail "$f did not fall back to the built-in list"
done
ok "malformed and missing JSON fall back to the same built-in list on both sides"

# 4. packaging.
grep 'phone-presets\.json' "$root/scripts/build_launcher.sh" | grep 'cp ' | grep -q 'RESOURCES_DIR' ||
  fail "build_launcher.sh does not cp phone-presets.json into Resources"
grep -qF '"Resources/phone-presets.json"' "$root/launcher/InstallCore.swift" ||
  fail "RuntimeInstall.payload lacks phone-presets.json"
ok "build_launcher.sh bundles the JSON and RuntimeInstall.payload carries it"
echo "PASS ($pass checks)"
