#!/usr/bin/env bash
# Stub all three inputs so the host OS and the user's override cannot mask a bad selection.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/main.swift" <<'SWIFT'
import Foundation

let versions = [(15, 8, false), (26, 0, false), (26, 3, false), (26, 4, true)]
let overrides: [(String?, String?)] = [
    ("legacy", "legacy"), ("modern", "modern"), ("auto", nil),
    (nil, nil), ("garbage", nil)
]
var checks = 0
for (major, minor, eligible) in versions {
    let os = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    for present in [false, true] {
        let automatic = eligible && present ? "modern" : "legacy"
        for (contents, forced) in overrides {
            let actual = RuntimeInstall.selectedVariant(
                osVersion: os,
                hasSymbol: { name in
                    precondition(name == "os_set_custom_x18_abi_enabled", name)
                    return present
                },
                readOverride: { url in
                    precondition(url.path == Paths.supportDir.path + "/runtime-variant", url.path)
                    return contents
                })
            let expected = forced ?? automatic
            precondition(actual.rawValue == expected,
                "\(major).\(minor) symbol=\(present) override=\(contents ?? "missing"): expected \(expected), got \(actual)")
            checks += 1
        }
    }
}
precondition(checks == 40)
print("PASS: \(checks)/40 runtime variant selections")
SWIFT

swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$TMP/selector"
"$TMP/selector"
