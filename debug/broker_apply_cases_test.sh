#!/usr/bin/env bash
# P2-BROKER-APPLY contract cases. Service hosts run the installed app stub, which
# runs the variant-selected runtime staged under the canonical name; the --gms
# path resolves through the same mapping. Cases:
#  1 forced modern -> resolved bytes == canonical, != -legacy
#  2 forced legacy -> resolved bytes == -legacy, != canonical
#  3 legacy -> modern flip -> resolveRuntime returns the new bytes after one restage
#  4 MACAPK_BROKER_RUNTIME override honoured only when nonempty (static)
#  5 nothing under launcher/ or runtime/java hard-codes a runtime path for service-host launch (grep)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Case 4: static check of the Java launch path.
SS="$ROOT/runtime/java/com/macapk/loader/SystemServer.java"
launch="$(awk '/private void launch\(PackageRecord/{f=1} f{print} f&&/^    }$/{exit}' "$SS")"
[ -n "$launch" ] || fail "SystemServer.launch not found"
grep -Eq 'runtime *!= *null *&& *!runtime\.isEmpty\(\)' <<<"$launch" ||
  fail "MACAPK_BROKER_RUNTIME must be honoured only when nonempty"
grep -q 'getenv("MACAPK_BROKER_RUNTIME")' <<<"$launch" || fail "launch lost MACAPK_BROKER_RUNTIME"

# Case 5: no hard-coded runtime path for service-host launch.
if grep -Eq 'macapk-runtime' <<<"$launch"; then
  fail "SystemServer.launch names a runtime path"
fi
if grep -rn 'macapk-runtime-legacy' "$ROOT/launcher" "$ROOT/runtime/java" --include='*.swift' --include='*.c' --include='*.java' |
  grep -v '^\S*:[0-9]*:\s*//' | grep -q .; then
  grep -rn 'macapk-runtime-legacy' "$ROOT/launcher" "$ROOT/runtime/java" --include='*.swift' --include='*.c' --include='*.java' >&2 || true
  fail "legacy runtime path hard-coded under launcher/ or runtime/java"
fi

cat >"$TMP/main.swift" <<'SWIFT'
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
let canonical = try Data(contentsOf: source.appendingPathComponent("Resources/macapk-runtime"))
let legacy = try Data(contentsOf: source.appendingPathComponent("Resources/macapk-runtime-legacy"))
precondition(canonical != legacy)

func resolved() throws -> Data {
    guard let url = RuntimeInstall.resolveRuntime() else { fatalError("runtime did not resolve") }
    precondition(url.path == root.appendingPathComponent("Resources/macapk-runtime").path,
                 "runtime not under the canonical staged name: \(url.path)")
    return try Data(contentsOf: url)
}

// Case 1: forced modern.
try Data("modern".utf8).write(to: override)
if case .failed(let m) = RuntimeInstall.install() { fatalError(m) }
var bytes = try resolved()
precondition(bytes == canonical && bytes != legacy, "modern did not resolve canonical bytes")

// Case 2: forced legacy (fresh restage over the modern one).
try Data("legacy".utf8).write(to: override)
if case .failed(let m) = RuntimeInstall.install() { fatalError(m) }
bytes = try resolved()
precondition(bytes == legacy && bytes != canonical, "legacy did not resolve -legacy bytes")

// Case 3: flip legacy -> modern, one restage via ensureStaged, then resolveRuntime.
precondition(unsetenv("MACAPK_RUNTIME_ROOT") == 0)
try Data("modern".utf8).write(to: override)
var stages = 0
_ = RuntimeInstall.ensureStaged(willStage: { stages += 1 })
precondition(stages == 1, "flip must restage exactly once, got \(stages)")
bytes = try resolved()
precondition(bytes == canonical && bytes != legacy, "after flip resolveRuntime returned stale bytes")
print("PASS: modern, legacy, flip cases resolve the variant-selected runtime")
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/cases"
HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1 \
  MACAPK_RUNTIME_ROOT="$TMP/Library/Application Support/Droidmac/runtime" \
  MACAPK_CANONICAL_APP="$TMP/Droidmac.app" "$TMP/cases"
echo "PASS: broker apply cases"
