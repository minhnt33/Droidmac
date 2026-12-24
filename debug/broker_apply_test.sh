#!/usr/bin/env bash
# P2-BROKER-APPLY: service hosts are launched through the installed app stub,
# which execs RuntimeInstall.ensureStaged's runtime. With legacy selected that
# runtime must be the shipped -legacy bytes, and no other path may name a
# canonical runtime. Static checks cover the Java launch path and the eager probe.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

SS="$ROOT/runtime/java/com/macapk/loader/SystemServer.java"
launch="$(awk '/private void launch\(PackageRecord/{f=1} f{print} f&&/^    }$/{exit}' "$SS")"
[ -n "$launch" ] || fail "SystemServer.launch not found"
grep -q 'MACAPK_BROKER_RUNTIME' <<<"$launch" || fail "launch lost the MACAPK_BROKER_RUNTIME dev override"
grep -q 'stubOf(bundle)' <<<"$launch" || fail "launch no longer runs the installed app stub"
if grep -Eq 'Resources/macapk-runtime|macapk-runtime"' <<<"$launch"; then
  fail "SystemServer.launch hard-codes a runtime path"
fi

grep -q '__macapk_x18_eager_probe' "$ROOT/runtime/src/main.cpp" || fail "main.cpp lost the eager x18 probe"
grep -q 'BIN/macapk-runtime-legacy:Resources/macapk-runtime-legacy' "$ROOT/runtime/scripts/build.sh" ||
  fail "build.sh no longer ships macapk-runtime-legacy"

cat >"$TMP/main.swift" <<'SWIFT'
import Foundation

let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let root = RuntimeInstall.stagedRoot
precondition(root.path == env["MACAPK_RUNTIME_ROOT"], "refusing to stage outside temporary home")
let source = URL(fileURLWithPath: env["MACAPK_CANONICAL_APP"]!).appendingPathComponent("Contents")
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
try Data("legacy".utf8).write(to: Paths.supportDir.appendingPathComponent("runtime-variant"))
precondition(RuntimeInstall.selectedVariant() == .legacy)
if case .failed(let message) = RuntimeInstall.install() { fatalError(message) }

// The stub path (ensureStaged) and the launcher's --gms path (resolveRuntime)
// must land on the same executable, and it must hold the legacy build.
precondition(unsetenv("MACAPK_RUNTIME_ROOT") == 0)
guard let viaStub = RuntimeInstall.ensureStaged(), let viaPanel = RuntimeInstall.resolveRuntime() else {
    fatalError("runtime did not resolve")
}
precondition(viaStub.path == viaPanel.path, "stub and launcher resolve different runtimes")
let bytes = try Data(contentsOf: viaStub)
let legacy = try Data(contentsOf: source.appendingPathComponent("Resources/macapk-runtime-legacy"))
let canonical = try Data(contentsOf: source.appendingPathComponent("Resources/macapk-runtime"))
precondition(bytes == legacy && bytes != canonical, "service-host runtime is not the legacy build")
precondition(fm.isExecutableFile(atPath: viaStub.path))
print("PASS: stub and --gms resolve the staged legacy runtime")
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/apply"
HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1 \
  MACAPK_RUNTIME_ROOT="$TMP/Library/Application Support/Droidmac/runtime" \
  MACAPK_CANONICAL_APP="$TMP/Droidmac.app" "$TMP/apply"
