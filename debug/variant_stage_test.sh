#!/usr/bin/env bash
# MACAPK_RUNTIME_ROOT is resolve-only. Relocate Application Support too so
# install() writes to that same isolated tree and cannot touch a live runtime.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/main.swift" <<'SWIFT'
import Foundation

let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let root = RuntimeInstall.stagedRoot
precondition(root.path == env["MACAPK_RUNTIME_ROOT"], "refusing to stage outside temporary home")
let source = URL(fileURLWithPath: env["MACAPK_CANONICAL_APP"]!).appendingPathComponent("Contents")
let override = Paths.supportDir.appendingPathComponent("runtime-variant")
let pair = ["Resources/macapk-runtime", "bin/macapk-elfexec"]
try fm.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
for rel in RuntimeInstall.requiredPayload.union(pair) {
    let file = source.appendingPathComponent(rel)
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(rel.utf8).write(to: file)
    if pair.contains(rel) {
        try Data(("legacy-" + rel).utf8).write(to: source.appendingPathComponent(rel + "-legacy"))
    }
}

func verify(_ suffix: String) throws {
    for rel in pair {
        let shipped = source.appendingPathComponent(rel + suffix)
        let staged = root.appendingPathComponent(rel)
        let expected = try Data(contentsOf: shipped)
        let actual = try Data(contentsOf: staged)
        precondition(actual == expected, "wrong bytes for \(rel) from \(shipped.path)")
        precondition(fm.isExecutableFile(atPath: staged.path))
        precondition(fm.isExecutableFile(atPath: shipped.path))
        precondition(!fm.fileExists(atPath: root.appendingPathComponent(rel + "-legacy").path))
    }
    let state = RuntimeInstall.state()
    precondition(state.installed && state.bundleRuntimeExecutable && !state.isStale, state.summary)
}

try Data("legacy".utf8).write(to: override)
if case .failed(let message) = RuntimeInstall.install() { fatalError(message) }
try verify("-legacy")
for rel in pair {
    precondition(!fm.isExecutableFile(atPath: source.appendingPathComponent(rel).path))
}
let runtime = root.appendingPathComponent(pair[0])
precondition(RuntimeInstall.resolveRuntime()?.path == runtime.path)
precondition(unsetenv("MACAPK_RUNTIME_ROOT") == 0)
var stages = 0
func ensure() {
    let resolved = RuntimeInstall.ensureStaged(willStage: { stages += 1 })
    precondition(resolved?.path == runtime.path)
}
ensure()
precondition(stages == 0)
try Data("modern".utf8).write(to: override)
let changed = RuntimeInstall.state()
precondition(!changed.bundleRuntimeExecutable && Set(changed.stalePayloadFiles) == Set(pair))
ensure()
try verify("")
ensure()
precondition(stages == 1)

// Changing only the inactive helper must not trigger a restage. When that
// variant is requested, an incomplete pair must leave the working tree intact.
try fm.removeItem(at: source.appendingPathComponent("bin/macapk-elfexec-legacy"))
try verify("")
try Data("legacy".utf8).write(to: override)
let incomplete = RuntimeInstall.install()
precondition(!incomplete.isOk && incomplete.message.contains("bin/macapk-elfexec-legacy"),
             incomplete.message)
try Data("modern".utf8).write(to: override)
try verify("")

let removed = RuntimeInstall.uninstall()
precondition(removed.isOk, removed.message)
for rel in pair + ["Resources/macapk-runtime-legacy"] {
    let file = source.appendingPathComponent(rel)
    precondition(fm.fileExists(atPath: file.path) && !fm.isExecutableFile(atPath: file.path))
}
try fm.removeItem(at: source.appendingPathComponent("bin/macapk-elfexec"))
let minimal = RuntimeInstall.install()
precondition(minimal.isOk && !RuntimeInstall.state().isStale, minimal.message)
print("PASS: canonical legacy pair, fresh second launch, modern restage, incomplete pair, uninstall and helper-free build")
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/stage"
HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1 \
    MACAPK_RUNTIME_ROOT="$TMP/Library/Application Support/Droidmac/runtime" \
    MACAPK_CANONICAL_APP="$TMP/Droidmac.app" "$TMP/stage"
