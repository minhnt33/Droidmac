#!/usr/bin/env bash
# Independent cases for P2-SELECTOR (AC-15): no caching across calls (designer 04),
# override file re-read on every call under Paths.supportDir (designer 05),
# and OS >= 26.4 is a version comparison, so 27.0 and 26.5 qualify.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/main.swift" <<'SWIFT'
import Foundation

func os(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
    OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
}

// Designer 04: one process, mutable inputs, auto override, no caching.
var curOS = os(26, 3)
var curSym = true
var seq: [String] = []
for (o, s) in [(os(26, 3), true), (os(26, 4), true), (os(26, 4), false), (os(26, 4), true)] {
    curOS = o; curSym = s
    let v = RuntimeInstall.selectedVariant(
        osVersion: curOS,
        hasSymbol: { _ in curSym },
        readOverride: { _ in "auto" })
    seq.append(v.rawValue)
}
precondition(seq == ["legacy", "modern", "legacy", "modern"], "no-cache sequence: \(seq)")

// Designer 05: the reader is consulted each call, at <supportDir>/runtime-variant.
var recorded: [String] = []
let contents: [String?] = ["legacy", "modern", "auto", nil, "garbage"]
var results: [String] = []
for c in contents {
    let v = RuntimeInstall.selectedVariant(
        osVersion: os(26, 4),
        hasSymbol: { _ in true },
        readOverride: { url in recorded.append(url.path); return c })
    results.append(v.rawValue)
}
precondition(recorded.count == 5, "reader called \(recorded.count) times")
precondition(recorded.allSatisfy { $0 == Paths.supportDir.path + "/runtime-variant" }, "\(recorded)")
precondition(results == ["legacy", "modern", "modern", "modern", "modern"], "\(results)")

// Inclusive numeric threshold: later majors/minors qualify under auto.
for (m, n) in [(26, 5), (27, 0)] {
    let v = RuntimeInstall.selectedVariant(osVersion: os(m, n), hasSymbol: { _ in true }, readOverride: { _ in nil })
    precondition(v == .modern, "\(m).\(n) should be modern")
}
print("PASS: variant selector no-cache / override-refresh / version-compare cases")
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/selector"
"$TMP/selector"
