#!/usr/bin/env bash
# P2-OVERRIDE (AC-15): set-variant only writes <supportDir>/runtime-variant; the env override is never read per process.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
L="$ROOT/launcher"
C="$TMP/Droidmac.app/Contents"
helper="$C/bin/macapk-installhelper"
mkdir -p "$C/bin"
echo 'enum BuildInfo { static let id = "variant-override-cases" }' >"$TMP/BuildInfo.swift"
build() {
  "$@" || "$@" || "$@"
}
build swiftc -parse-as-library -framework AppKit -o "$helper" "$L/InstallHelperMain.swift" \
  "$L/InstallCore.swift" "$L/BundleGenerator.swift" "$TMP/BuildInfo.swift"

cat >"$TMP/main.swift" <<'SWIFT'
import Foundation
let env = ProcessInfo.processInfo.environment
precondition(Paths.supportDir.path == env["TEST_SUPPORT"], "refusing to use live support directory")
let source = URL(fileURLWithPath: env["MACAPK_CANONICAL_APP"]!).appendingPathComponent("Contents")
switch CommandLine.arguments[1] {
case "select":
    print(RuntimeInstall.selectedVariant().rawValue)
case "stage":
    let pair = ["Resources/macapk-runtime", "bin/macapk-elfexec"]
    for rel in RuntimeInstall.requiredPayload.union(pair) {
        let file = source.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(rel.utf8).write(to: file)
        if pair.contains(rel) { try Data(("legacy-" + rel).utf8).write(to: source.appendingPathComponent(rel + "-legacy")) }
    }
    let r = RuntimeInstall.install()
    precondition(r.isOk, r.message)
default:
    print(RuntimeInstall.state(extraSources: [source]).isStale ? "stale" : "fresh")
}
SWIFT
build swiftc "$L/InstallCore.swift" "$TMP/main.swift" -o "$TMP/probe"
export HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1
export TEST_SUPPORT="$TMP/Library/Application Support/Droidmac" MACAPK_CANONICAL_APP="$TMP/Droidmac.app"
unset MACAPK_RUNTIME_ROOT DROIDMAC_FORCE_RUNTIME
file="$TEST_SUPPORT/runtime-variant"
automatic="$("$TMP/probe" select)"

# 1. set-variant writes only the override file (no runtime install, no stray files).
"$helper" set-variant legacy
[[ "$(cat "$file")" == legacy ]] || {
  echo "FAIL 1: file content"
  exit 1
}
[[ ! -e "$TEST_SUPPORT/runtime" ]] || {
  echo "FAIL 1: runtime dir created"
  exit 1
}
[[ "$(ls -A "$TEST_SUPPORT")" == runtime-variant ]] || {
  echo "FAIL 1: extra files: $(ls -A "$TEST_SUPPORT")"
  exit 1
}

# 2. env DROIDMAC_FORCE_RUNTIME is not honoured per process; the file wins.
[[ "$(DROIDMAC_FORCE_RUNTIME=modern "$TMP/probe" select)" == legacy ]] || {
  echo "FAIL 2: env overrode file"
  exit 1
}

# 3. rewrite legacy -> modern -> auto: file, stub-side selection and helper staleness agree each time.
"$TMP/probe" stage
agree() {
  local want="$1" stale=false word=fresh
  if [[ "$want" == modern ]]; then
    stale=true
    word=stale
  fi
  [[ "$("$TMP/probe" select)" == "$want" ]] || {
    echo "FAIL 3: selected != $want"
    exit 1
  }
  [[ "$("$TMP/probe" state)" == "$word" ]] || {
    echo "FAIL 3: probe staleness for $want"
    exit 1
  }
  [[ "$("$helper" runtime-status --json)" == *"\"stale\":\"$stale\""* ]] || {
    echo "FAIL 3: helper staleness for $want"
    exit 1
  }
}
agree legacy
"$helper" set-variant modern
[[ "$(cat "$file")" == modern ]]
agree modern
"$helper" set-variant auto
[[ "$(cat "$file")" == auto ]]
agree "$automatic"

# 4. invalid value is rejected with exit 2 and leaves the file untouched.
rc=0
"$helper" set-variant bogus 2>/dev/null || rc=$?
[[ "$rc" == 2 && "$(cat "$file")" == auto ]] || {
  echo "FAIL 4: rc=$rc"
  exit 1
}

# 5. unwritable target reports exit 5 with a message.
rm "$file"
mkdir "$file"
rc=0
"$helper" set-variant legacy 2>"$TMP/err" || rc=$?
[[ "$rc" == 5 && -s "$TMP/err" ]] || {
  echo "FAIL 5: rc=$rc"
  exit 1
}
echo "PASS: variant_override_cases"
