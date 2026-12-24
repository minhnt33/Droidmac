#!/bin/bash
# P5-CRASH-VIEW host test: with a planted hs_err and ANR dump in a temp logs
# dir, both are listed (newest first, noise ignored) and Reveal targets each file.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
L="$ROOT/launcher"
T="$(mktemp -d /tmp/crash-report-test.XXXXXX)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home/Library" "$T/logs"

cat >"$T/BuildInfo.generated.swift" <<'EOF'
enum BuildInfo {
    static let id = "crash-report-test"
    static let releaseVersion: String? = nil
}
EOF

cat >"$T/main.swift" <<'EOF'
import Foundation

@main
struct CrashReportTest {
    static func fail(_ m: String) -> Never {
        FileHandle.standardError.write(Data(("FAIL: " + m + "\n").utf8))
        exit(1)
    }

    static func main() {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        func plant(_ name: String, _ age: TimeInterval) {
            let u = dir.appendingPathComponent(name)
            fm.createFile(atPath: u.path, contents: Data("x".utf8))
            try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: u.path)
        }
        plant("hs_err_pid4242.log", 100)
        plant("ANR_20261224-101500_pid4242.txt", 10)
        plant("macapk_launcher.log", 1)
        plant("hs_err_pidabc.log", 1)
        plant("install.log", 1)

        let reports = CrashReportScanner.scan(dirs: [dir, dir, dir.appendingPathComponent("missing")])
        guard reports.map(\.name) == ["ANR_20261224-101500_pid4242.txt", "hs_err_pid4242.log"] else {
            fail("listing was \(reports.map(\.name))")
        }
        guard reports.map(\.kind) == [.anr, .crash] else { fail("kinds \(reports.map(\.kind))") }
        guard reports.allSatisfy({ $0.size == 1 }) else { fail("sizes") }
        for r in reports {
            var got: [URL] = []
            CrashReportScanner.reveal(r) { got = $0 }
            guard got == [dir.appendingPathComponent(r.name)] else { fail("reveal target for \(r.name): \(got)") }
        }
        print("ok: hs_err and ANR listed newest first, noise ignored, reveal targets each file")
    }
}
EOF

swiftc -Onone -parse-as-library -target arm64-apple-macos15.0 -framework AppKit -framework SwiftUI \
  -o "$T/crash-report-test" "$T/main.swift" "$L/CrashReportView.swift" "$L/InstallCore.swift" \
  "$T/BuildInfo.generated.swift"
HOME="$T/home" CFFIXED_USER_HOME="$T/home" "$T/crash-report-test" "$T/logs"
