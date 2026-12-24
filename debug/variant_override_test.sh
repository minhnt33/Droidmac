#!/usr/bin/env bash
# Exercise the real CLI against the same state queries used by the launcher and stub.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
L="$ROOT/launcher"
C="$TMP/Droidmac.app/Contents"
helper="$C/bin/macapk-installhelper"
mkdir -p "$C/bin"
echo 'enum BuildInfo { static let id = "variant-override-test" }' > "$TMP/BuildInfo.swift"
swiftc -parse-as-library -framework AppKit -o "$helper" "$L/InstallHelperMain.swift" \
    "$L/InstallCore.swift" "$L/BundleGenerator.swift" "$TMP/BuildInfo.swift"

cat > "$TMP/main.swift" <<'SWIFT'
import Foundation

let env = ProcessInfo.processInfo.environment
precondition(Paths.supportDir.path == env["TEST_SUPPORT"], "refusing to use live support directory")
let source = URL(fileURLWithPath: env["MACAPK_CANONICAL_APP"]!).appendingPathComponent("Contents")
switch CommandLine.arguments[1] {
case "auto":
    print(RuntimeInstall.selectedVariant().rawValue)
case "stage":
    let pair = ["Resources/macapk-runtime", "bin/macapk-elfexec"]
    for rel in RuntimeInstall.requiredPayload.union(pair) {
        let file = source.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(rel.utf8).write(to: file)
        if pair.contains(rel) {
            try Data(("legacy-" + rel).utf8).write(to: source.appendingPathComponent(rel + "-legacy"))
        }
    }
    let result = RuntimeInstall.install()
    precondition(result.isOk, result.message)
default:
    let expected = CommandLine.arguments[1]
    precondition(RuntimeInstall.selectedVariant().rawValue == expected)
    for state in [RuntimeInstall.state(), RuntimeInstall.state(extraSources: [source])] {
        precondition(state.installed && state.isStale == (expected != "legacy"), state.summary)
    }
}
SWIFT
swiftc "$L/InstallCore.swift" "$TMP/main.swift" -o "$TMP/probe"
export HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1
export TEST_SUPPORT="$TMP/Library/Application Support/Droidmac" MACAPK_CANONICAL_APP="$TMP/Droidmac.app"
unset MACAPK_RUNTIME_ROOT DROIDMAC_FORCE_RUNTIME
file="$TEST_SUPPORT/runtime-variant"
automatic="$("$TMP/probe" auto)"
export DROIDMAC_FORCE_RUNTIME=modern
"$helper" set-variant legacy
[[ "$(cat "$file")" == legacy && ! -e "$TEST_SUPPORT/runtime" ]]
"$TMP/probe" stage

check_state() {
    local expected="$1" stale=false status
    if [[ "$expected" == modern ]]; then stale=true; fi
    "$TMP/probe" "$expected"
    status="$("$helper" runtime-status --json)"
    [[ "$status" == *"\"stale\":\"$stale\""* ]]
}
check_state legacy
if [[ "$automatic" == modern ]]; then export DROIDMAC_FORCE_RUNTIME=legacy; fi
"$helper" set-variant auto
[[ "$(cat "$file")" == auto ]]
check_state "$automatic"
export DROIDMAC_FORCE_RUNTIME=legacy
"$helper" set-variant modern
[[ "$(cat "$file")" == modern ]]
check_state modern
reject() {
    local rc=0 before
    before="$(cat "$file")"
    "$helper" set-variant "$@" 2>"$TMP/error" || rc=$?
    [[ "$rc" == 2 && "$(cat "$file")" == "$before" ]]
}
reject ""
reject invalid
reject legacy auto
reject legacy --source android
"$helper" set-variant
[[ "$(cat "$file")" == legacy ]]
check_state legacy
export DROIDMAC_FORCE_RUNTIME=invalid
reject
unset DROIDMAC_FORCE_RUNTIME
reject
mv "$file" "$TMP/saved"
mkdir "$file"
rc=0
"$helper" set-variant auto 2>"$TMP/error" || rc=$?
[[ "$rc" == 5 && -s "$TMP/error" ]]
echo "PASS: shared variant selection, staleness, argument and write errors"
