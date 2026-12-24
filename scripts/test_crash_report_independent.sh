#!/bin/bash
# P5-CRASH-VIEW independent test: scan lists only valid hs_err / ANR files,
# newest first, tolerates missing/duplicate dirs, and Reveal targets the file.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
L="$ROOT/launcher"
mkdir -p /tmp/w13t
T="$(mktemp -d /tmp/w13t/crt.XXXX)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home/Library" "$T/mixed" "$T/empty" "$T/a" "$T/b"

# Scenario 1: mixed dir (valid + noise)
: >"$T/mixed/hs_err_pid123.log"
: >"$T/mixed/ANR_20261224-101500_pid77.txt"
: >"$T/mixed/hs_err_pidX.log"
: >"$T/mixed/hs_err_pid12.txt"
: >"$T/mixed/ANR_.log"
: >"$T/mixed/random.txt"
mkdir -p "$T/mixed/hs_err_pid9.log"

# Scenario 2: two dirs, mtimes distinct (a/old oldest, b/mid, a/new newest)
: >"$T/a/hs_err_pid1.log"
touch -t 202601010000 "$T/a/hs_err_pid1.log"
: >"$T/b/ANR_20261224-101500_pid2.txt"
touch -t 202602010000 "$T/b/ANR_20261224-101500_pid2.txt"
: >"$T/a/hs_err_pid3.log"
touch -t 202603010000 "$T/a/hs_err_pid3.log"

cat >"$T/BuildInfo.generated.swift" <<'EOF'
enum BuildInfo {
    static let id = "x"
    static let releaseVersion: String? = nil
}
EOF

cat >"$T/main.swift" <<'EOF'
import Foundation

@main
struct CrashReportIndependent {
    static var passes = 0
    static func check(_ ok: Bool, _ m: String) {
        if !ok {
            FileHandle.standardError.write(Data(("FAIL: " + m + "\n").utf8))
            exit(1)
        }
        passes += 1
        print("PASS: " + m)
    }
    static func names(_ r: [CrashReport]) -> [String] { r.map { $0.url.lastPathComponent } }

    static func main() {
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        let mixed = base.appendingPathComponent("mixed")
        let empty = base.appendingPathComponent("empty")
        let a = base.appendingPathComponent("a")
        let b = base.appendingPathComponent("b")

        // 1. mixed dir: only the two valid files
        let m = CrashReportScanner.scan(dirs: [mixed])
        check(Set(names(m)) == ["hs_err_pid123.log", "ANR_20261224-101500_pid77.txt"] && m.count == 2,
              "mixed dir lists exactly the two valid reports, got \(names(m))")

        // 2. ordering newest first across two dirs
        let o = CrashReportScanner.scan(dirs: [a, b])
        check(names(o) == ["hs_err_pid3.log", "ANR_20261224-101500_pid2.txt", "hs_err_pid1.log"],
              "newest first across dirs, got \(names(o))")

        // 3. missing dir and duplicate dir
        let missing = base.appendingPathComponent("does-not-exist")
        let d = CrashReportScanner.scan(dirs: [missing, a, a, missing])
        check(names(d).sorted() == ["hs_err_pid1.log", "hs_err_pid3.log"],
              "missing and duplicate dirs: no crash, no duplicates, got \(names(d))")

        // 4. reveal passes exactly the file URL
        var got: [URL] = []
        CrashReportScanner.reveal(o[0]) { got = $0 }
        check(got.count == 1 && got[0].resolvingSymlinksInPath().path
                == a.appendingPathComponent("hs_err_pid3.log").resolvingSymlinksInPath().path,
              "reveal opener receives exactly the file URL, got \(got)")

        // 5. empty dir
        check(CrashReportScanner.scan(dirs: [empty]).isEmpty, "empty dir yields empty list")

        print("passed \(passes) checks")
    }
}
EOF

swiftc -Onone -parse-as-library -target arm64-apple-macos15.0 -framework AppKit -framework SwiftUI \
  -o "$T/crt" "$T/main.swift" "$L/CrashReportView.swift" "$L/InstallCore.swift" \
  "$T/BuildInfo.generated.swift"
HOME="$T/home" CFFIXED_USER_HOME="$T/home" "$T/crt" "$T"
