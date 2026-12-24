#!/usr/bin/env bash
# staged-variant.json sidecar: an override flip or OS-build change makes the
# staged runtime stale exactly once; the dequarantine marker names the variant;
# uninstall leaves no executable (or unreadable) -legacy payload file.
# Temp HOME + MACAPK_RUNTIME_ROOT so nothing touches a live runtime.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/main.swift" <<'SWIFT'
import Foundation

let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let root = RuntimeInstall.stagedRoot
precondition(root.path == env["MACAPK_RUNTIME_ROOT"], "refusing to stage outside temporary home")
precondition(Paths.supportDir.path.hasPrefix(env["HOME"]!), "support dir not isolated")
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

func sidecar() -> [String: String]? {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("staged-variant.json")) else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: String]
}
func marker() -> String? {
    try? String(contentsOf: root.appendingPathComponent(".dequarantined"), encoding: .utf8)
}

var osBuild = "24A1"
RuntimeInstall.osBuildProvider = { osBuild }
try Data("legacy".utf8).write(to: override)
precondition(RuntimeInstall.install().isOk)
precondition(sidecar() == ["variant": "legacy", "os_build": "24A1"], "\(String(describing: sidecar()))")
precondition(!RuntimeInstall.state().isStale)
RuntimeInstall.dequarantineStagedOnce()
precondition(marker()?.contains("legacy") == true, marker() ?? "nil")

precondition(unsetenv("MACAPK_RUNTIME_ROOT") == 0)
var stages = 0
func ensure() { _ = RuntimeInstall.ensureStaged(willStage: { stages += 1 }) }
ensure()
precondition(stages == 0, "fresh stage must not restage")

// Override flip: stale once, restage, fresh.
try Data("modern".utf8).write(to: override)
precondition(RuntimeInstall.state().isStale)
ensure()
precondition(stages == 1 && sidecar()?["variant"] == "modern")
precondition(!RuntimeInstall.state().isStale)
precondition(marker()?.contains("modern") == true && marker()?.contains("legacy") == false, marker() ?? "nil")
ensure()
precondition(stages == 1, "second launch must not restage")

// The sidecar alone detects staleness even when every payload file matches.
osBuild = "25A9"
let st = RuntimeInstall.state()
precondition(st.isStale && st.stalePayloadFiles.isEmpty && st.variantMismatch)
ensure()
precondition(stages == 2 && sidecar()?["os_build"] == "25A9" && !RuntimeInstall.state().isStale)
ensure()
precondition(stages == 2)

// Missing sidecar (a tree staged by an older build) restages once.
try fm.removeItem(at: root.appendingPathComponent("staged-variant.json"))
precondition(RuntimeInstall.state().isStale)
ensure()
precondition(stages == 3 && !RuntimeInstall.state().isStale)

// Uninstall leaves no executable payload file, -legacy ones included.
precondition(RuntimeInstall.uninstall().isOk)
for rel in pair + pair.map({ $0 + "-legacy" }) {
    let p = source.appendingPathComponent(rel).path
    precondition(fm.fileExists(atPath: p) && !fm.isExecutableFile(atPath: p) && fm.isReadableFile(atPath: p), rel)
}
print("PASS: sidecar flip/OS/missing restage once, marker names variant, uninstall covers -legacy")
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/sidecar"
HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1 \
  MACAPK_RUNTIME_ROOT="$TMP/Library/Application Support/Droidmac/runtime" \
  MACAPK_CANONICAL_APP="$TMP/Droidmac.app" "$TMP/sidecar"
