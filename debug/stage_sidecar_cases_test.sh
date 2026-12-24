#!/usr/bin/env bash
# Edge cases for the staged-variant.json sidecar beyond stage_sidecar_test.sh:
# corrupt sidecar, os_build-only mismatch, auto->same-variant no spurious
# restage, marker rewrite on variant restage, restage idempotence, exact keys.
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
let sidecarURL = root.appendingPathComponent(RuntimeInstall.sidecarName)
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

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("ok   - \(name)") } else { failures += 1; print("FAIL - \(name)") }
}
func rawKeys() -> Set<String>? {
    guard let d = try? Data(contentsOf: sidecarURL),
          let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
    return Set(o.keys)
}
func sidecarVariant() -> String? {
    guard let d = try? Data(contentsOf: sidecarURL),
          let o = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { return nil }
    return o["variant"]
}
func marker() -> String? {
    try? String(contentsOf: root.appendingPathComponent(".dequarantined"), encoding: .utf8)
}

var osBuild = "24A1"
RuntimeInstall.osBuildProvider = { osBuild }
try Data("legacy".utf8).write(to: override)
precondition(RuntimeInstall.install().isOk)
RuntimeInstall.dequarantineStagedOnce()
let markerLegacy = marker()

precondition(unsetenv("MACAPK_RUNTIME_ROOT") == 0)
var stages = 0
func ensure() { _ = RuntimeInstall.ensureStaged(willStage: { stages += 1 }) }

// Sidecar has exactly the keys variant and os_build.
check(rawKeys() == ["variant", "os_build"], "sidecar keys are exactly variant and os_build")

// Idempotence: consecutive ensureStaged with no change never restage.
ensure(); ensure()
check(stages == 0 && !RuntimeInstall.state().isStale, "two ensureStaged with no change: no restage")

// Marker A then variant B restage: marker rewritten to name B only.
check(markerLegacy?.contains("legacy") == true, "marker names variant A before the flip")
try Data("modern".utf8).write(to: override)
ensure()
let markerModern = marker()
check(stages == 1 && sidecarVariant() == "modern", "variant flip restages once")
check(markerModern?.contains("modern") == true && markerModern?.contains("legacy") == false,
      "marker rewritten to contain variant B and not A")
check(markerModern != markerLegacy, "marker content differs between variants")

// Hand-edited sidecar: matching variant, different os_build -> stale; restage heals it.
try Data(#"{"os_build":"OLD","variant":"modern"}"#.utf8).write(to: sidecarURL)
let st = RuntimeInstall.state()
check(st.isStale && st.variantMismatch && st.stalePayloadFiles.isEmpty, "same variant, different os_build is stale")
ensure()
check(stages == 2 && !RuntimeInstall.state().isStale, "os_build mismatch restages exactly once")
ensure()
check(stages == 2, "no second restage after os_build heal")

// Corrupt / non-JSON sidecar: stale, nil from the reader, one restage, then fresh.
try Data("not json {".utf8).write(to: sidecarURL)
check(RuntimeInstall.stagedSidecar() == nil, "corrupt sidecar reads as nil")
check(RuntimeInstall.state().isStale, "corrupt sidecar is stale")
ensure()
check(stages == 3 && !RuntimeInstall.state().isStale && sidecarVariant() == "modern", "corrupt sidecar restages once then fresh")
ensure()
check(stages == 3, "no restage after corrupt-sidecar heal")

// Auto selection: staging under auto, then pinning the same resolved variant, is not stale.
try RuntimeInstall.setVariant(nil)
ensure()
let resolved = sidecarVariant() ?? "?"
check(["legacy", "modern"].contains(resolved) && !RuntimeInstall.state().isStale, "auto stages and is fresh")
let before = stages
try Data(resolved.utf8).write(to: override)
check(!RuntimeInstall.state().isStale, "pinning the auto-resolved variant is not stale")
try RuntimeInstall.setVariant(nil)
check(!RuntimeInstall.state().isStale, "setVariant(nil) back to auto resolving the same variant is not stale")
ensure()
check(stages == before, "auto round-trip causes no spurious restage")

print(failures == 0 ? "PASS: stage_sidecar_cases" : "FAILED: \(failures) case(s)")
exit(failures == 0 ? 0 : 1)
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/sidecar_cases"
HOME="$TMP" CFFIXED_USER_HOME="$TMP" MACAPK_KEEP_BACKGROUND=1 \
  MACAPK_RUNTIME_ROOT="$TMP/Library/Application Support/Droidmac/runtime" \
  MACAPK_CANONICAL_APP="$TMP/Droidmac.app" "$TMP/sidecar_cases"
