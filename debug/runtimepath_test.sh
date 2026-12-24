#!/usr/bin/env bash
# A shipped modern executable must never win over a staged legacy pair,
# even on first launch or after deliberate removal.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/Droidmac.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
printf modern > "$APP/Contents/Resources/macapk-runtime"
chmod +x "$APP/Contents/Resources/macapk-runtime"

# Exercise the launcher's resolver without starting SwiftUI.
{
    echo 'import Foundation'
    sed -n '/^private let kRuntimeBinaryName /p; /^private let kRuntimeDevTreePath /p; /^    func runtimePath()/,/^    }$/p' "$ROOT/launcher/MacApkLauncherApp.swift"
    cat <<'SWIFT'
let fm = FileManager.default
let source = Bundle.main.bundleURL.appendingPathComponent("Contents")
let root = RuntimeInstall.stagedRoot
precondition(root.path == ProcessInfo.processInfo.environment["EXPECTED_ROOT"])
precondition(Bundle.main.path(forResource: "macapk-runtime", ofType: nil) != nil)
try fm.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
try Data("legacy".utf8).write(to: Paths.supportDir.appendingPathComponent("runtime-variant"))
for rel in RuntimeInstall.requiredPayload.union(["Resources/macapk-runtime", "bin/macapk-elfexec"]) {
    let file = source.appendingPathComponent(rel)
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("modern".utf8).write(to: file)
    if rel == "Resources/macapk-runtime" || rel == "bin/macapk-elfexec" {
        try Data("legacy".utf8).write(to: source.appendingPathComponent(rel + "-legacy"))
    }
}
let expected = root.appendingPathComponent("Resources/macapk-runtime")
guard runtimePath() == expected.path else {
    print("FAIL: launcher did not resolve the staged canonical runtime")
    exit(1)
}
let bytes = try Data(contentsOf: expected)
precondition(bytes == Data("legacy".utf8))
try Data().write(to: RuntimeInstall.removedMarkerURL)
precondition(runtimePath() == nil, "removed runtime must not fall back to the bundle")
print("PASS: launcher stages canonical legacy runtime and respects removal")
SWIFT
} > "$TMP/main.swift"
swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$APP/Contents/MacOS/Droidmac"
HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1 MACAPK_RUNTIME_ROOT="" \
    EXPECTED_ROOT="$TMP/Library/Application Support/Droidmac/runtime" \
    MACAPK_CANONICAL_APP="$APP" "$APP/Contents/MacOS/Droidmac"
