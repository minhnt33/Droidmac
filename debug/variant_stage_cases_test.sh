#!/usr/bin/env bash
# Independent cases for P2-STAGE-MAP (AC-14), designer AC14-01/02/03/04/05.
# Everything runs under a temp HOME + MACAPK_RUNTIME_ROOT; the real
# Application Support and /Applications are never touched.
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
precondition(unsetenv("MACAPK_RUNTIME_ROOT") == 0)
precondition(RuntimeInstall.stagedRoot.path == root.path, "default root must equal the isolated root")
let source = URL(fileURLWithPath: env["MACAPK_CANONICAL_APP"]!).appendingPathComponent("Contents")
let pair = ["Resources/macapk-runtime", "bin/macapk-elfexec"]
let override = Paths.supportDir.appendingPathComponent("runtime-variant")

func put(_ rel: String, _ s: String) throws {
    let f = source.appendingPathComponent(rel)
    try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(s.utf8).write(to: f)
}
func bytes(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data("<missing>".utf8) }
func staged(_ rel: String) -> URL { root.appendingPathComponent(rel) }
func seed() throws {
    for rel in RuntimeInstall.requiredPayload { try put(rel, "payload-" + rel) }
    for rel in pair {
        try put(rel, "modern-" + rel)
        try put(rel + "-legacy", "legacy-" + rel)
    }
}
try fm.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
try Data("legacy".utf8).write(to: override)
try seed()

// AC14-02 / AC14-03: clean legacy stage -> canonical names hold legacy bytes; second look is fresh.
let r = RuntimeInstall.ensureStaged()
precondition(r != nil, "ensureStaged failed")
for rel in pair {
    precondition(bytes(staged(rel)) == Data(("legacy-" + rel).utf8), "AC14-02 \(rel)")
}
precondition(!RuntimeInstall.state().isStale, "AC14-03 first")
precondition(!RuntimeInstall.state().isStale, "AC14-03 second")

// AC14-04: change only one legacy source (different length) -> only its destination is stale.
for changed in pair {
    try put(changed + "-legacy", "legacy-much-longer-content-" + changed)
    let stale = Set(RuntimeInstall.staleFiles(source: source, variant: .legacy))
    precondition(stale.contains(changed), "AC14-04 \(changed) not stale: \(stale)")
    for other in pair where other != changed {
        precondition(!stale.contains(other), "AC14-04 \(other) wrongly stale")
    }
    try put(changed + "-legacy", "legacy-" + changed)
    precondition(RuntimeInstall.staleFiles(source: source, variant: .legacy).filter { pair.contains($0) }.isEmpty,
                 "AC14-04 restore not clean")
}

// AC14-05: change only the unselected modern sources -> nothing stale for legacy.
for rel in pair { try put(rel, "modern-changed-different-length-" + rel) }
precondition(RuntimeInstall.staleFiles(source: source, variant: .legacy).filter { pair.contains($0) }.isEmpty,
             "AC14-05 modern change affected legacy comparison")
precondition(!RuntimeInstall.state().isStale, "AC14-05 state stale")

// AC14-01: incomplete legacy pair (each omission) is rejected; working canonical files untouched.
for omitted in pair {
    try seed()
    precondition(RuntimeInstall.ensureStaged() != nil)
    let before = pair.map { bytes(staged($0)) }
    for rel in pair { try put(rel + "-legacy", "NEW-legacy-different-" + rel) }
    try fm.removeItem(at: source.appendingPathComponent(omitted + "-legacy"))
    let res = RuntimeInstall.install()
    precondition(!res.isOk, "AC14-01 accepted incomplete pair missing \(omitted)")
    let after = pair.map { bytes(staged($0)) }
    precondition(before == after, "AC14-01 canonical changed after rejected install (omitted \(omitted))")
    precondition(pair.allSatisfy { fm.isExecutableFile(atPath: staged($0).path) }, "AC14-01 not executable")
}
print("PASS: P2-STAGE-MAP cases AC14-01..05")
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/stage"
HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1 \
  MACAPK_RUNTIME_ROOT="$TMP/Library/Application Support/Droidmac/runtime" \
  MACAPK_CANONICAL_APP="$TMP/Droidmac.app" "$TMP/stage"
