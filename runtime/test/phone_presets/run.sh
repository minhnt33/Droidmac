#!/bin/bash
# P4-PRESETS-JSON host gate: the runtime parser (macapk/phone_presets.h) and the
# launcher's Swift loader (PhonePreset in MacApkLauncherApp.swift) read the same
# JSON into the same list; editing the JSON changes both; both compiled-in
# fallbacks equal the shipped JSON; build_launcher.sh bundles the file.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
json="$root/launcher/Resources/phone-presets.json"
swift_src="$root/launcher/MacApkLauncherApp.swift"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/presets.XXXX)"
fail() {
  echo "FAIL: $*" >&2
  exit 1
}

clang++ -std=c++17 -Wall -Wextra -Werror -I"$here/../../include" -o "$out/dump" "$here/dump.cpp"

{
  echo "import Foundation"
  awk '/^\/\/ BEGIN PHONE-PRESETS/{f=1;next} /^\/\/ END PHONE-PRESETS/{f=0} f' "$swift_src"
} >"$out/loader.swift"
grep -q 'struct PhonePreset' "$out/loader.swift" || fail "PHONE-PRESETS markers not found in $swift_src"
cp "$here/swift_main.swift" "$out/main.swift"
swiftc -Onone -target arm64-apple-macos15.0 -o "$out/swiftdump" "$out/main.swift" "$out/loader.swift"

same() { # same <label> <json-path>
  "$out/dump" "$2" >"$out/rt.txt" 2>"$out/rt.err"
  "$out/swiftdump" "$2" >"$out/sw.txt" 2>/dev/null
  diff -u "$out/rt.txt" "$out/sw.txt" || fail "$1: runtime and launcher lists differ"
  echo "ok: $1 ($(wc -l <"$out/rt.txt" | tr -d ' ') presets, both UIs identical)"
}

same "shipped JSON" "$json"
cp "$out/rt.txt" "$out/rt_json.txt"
[ "$(wc -l <"$out/rt_json.txt" | tr -d ' ')" -ge 2 ] || fail "shipped JSON yields too few presets"
grep -q '^auto|0|0|' "$out/rt_json.txt" || fail "shipped JSON lost the auto preset"
grep -q "json:$json" "$out/rt.err" || fail "runtime did not log the json source"

"$out/dump" --builtin >"$out/rt_builtin.txt"
"$out/swiftdump" --builtin >"$out/sw_builtin.txt"
diff -u "$out/rt_json.txt" "$out/rt_builtin.txt" || fail "runtime Builtin() differs from the shipped JSON"
diff -u "$out/rt_json.txt" "$out/sw_builtin.txt" || fail "launcher builtin differs from the shipped JSON"
echo "ok: both compiled-in fallbacks equal the shipped JSON"

# Editing the JSON changes both UIs; invalid entries are dropped identically.
printf '%s\n' '{ "presets": [' \
  '  { "id": "auto", "label": "Auto", "width": 0, "height": 0 },' \
  '  { "id": "300x500", "label": "Edited × \"quoted\" 😀", "width": 300, "height": 500 },' \
  '  { "id": "300x500", "label": "duplicate id dropped", "width": 1, "height": 2 },' \
  '  { "id": "bad", "label": "negative", "width": -1, "height": 5 },' \
  '  { "id": "frac", "label": "fractional", "width": 1.5, "height": 5 },' \
  '  { "id": "", "label": "empty id", "width": 1, "height": 2 },' \
  '  { "id": "nolabel", "width": 1, "height": 2 },' \
  '  { "id": "bool", "label": "bool width", "width": true, "height": 2 },' \
  '  "not an object",' \
  '  { "id": "extra", "label": "ignores unknown keys", "width": 10, "height": 20, "note": [1, {"a": null}] }' \
  '] }' >"$out/edit.json"
same "edited JSON" "$out/edit.json"
grep -q '^300x500|300|500|Edited' "$out/rt.txt" || fail "edit not reflected"
[ "$(wc -l <"$out/rt.txt" | tr -d ' ')" -eq 3 ] || fail "edited JSON should keep exactly 3 valid presets"

# Broken, empty or missing JSON falls back to the compiled-in list in both UIs.
printf '{ "presets": [ ' >"$out/broken.json"
printf '{ "presets": [] }' >"$out/empty.json"
for f in broken.json empty.json missing.json; do
  same "fallback for $f" "$out/$f"
  diff -u "$out/rt_json.txt" "$out/rt.txt" || fail "$f did not fall back to the shipped list"
  grep -q 'builtin' "$out/rt.err" || fail "runtime did not log the builtin source for $f"
done

grep -E 'cp .*Resources/phone-presets\.json.*RESOURCES_DIR' "$root/scripts/build_launcher.sh" >/dev/null ||
  fail "build_launcher.sh does not copy phone-presets.json into the bundle Resources"
echo "ok: build_launcher.sh bundles phone-presets.json"

# The staged runtime lives outside the launcher bundle, so the file must ride in the
# staged payload (InstallCore) and in build.sh's matching sync pair, or the staged
# runtime never finds it and the menu silently uses the built-in list.
grep -qF '"Resources/phone-presets.json",' "$root/launcher/InstallCore.swift" ||
  fail "RuntimeInstall.payload lacks Resources/phone-presets.json"
grep -qF '"$BIN/phone-presets.json:Resources/phone-presets.json"' "$root/runtime/scripts/build.sh" ||
  fail "build.sh sync_payload_into lacks the phone-presets.json pair"
grep -qE 'cp .*launcher/Resources/phone-presets\.json.*\$BIN/phone-presets\.json' "$root/runtime/scripts/build.sh" ||
  fail "build.sh does not copy phone-presets.json next to build/bin/macapk-runtime"
echo "ok: staged payload and build.sh sync carry phone-presets.json"
echo "PASS"
