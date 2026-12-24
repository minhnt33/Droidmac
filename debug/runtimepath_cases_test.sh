#!/usr/bin/env bash
# Independent cases for P2-RUNTIMEPATH (AC-14): runtimePath() returns the STAGED
# canonical runtime, never an in-bundle "-legacy" binary, and every guest flow
# (peek, --gms, --apk) obtains it through that one function.
# Everything runs under a temp HOME; real Application Support and /Applications
# are never touched.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/launcher/MacApkLauncherApp.swift"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Case 1 (AC-14 verification column): no in-bundle legacy runtime name in the launcher.
if grep -n 'macapk-runtime-legacy' "$SRC"; then
  echo "FAIL case1: launcher references macapk-runtime-legacy"
  exit 1
fi

# Case 2 (AC-14): the launcher never resolves the runtime from the app bundle directly.
if grep -nE 'forResource: *"macapk-runtime' "$SRC"; then
  echo "FAIL case2: launcher resolves runtime from Bundle resources"
  exit 1
fi

# Case 3 (AC-14): peek / --gms / --apk flows each take the runtime from model.runtimePath().
# Locate each flow's argv construction and require a runtimePath() call shortly before it.
for flag in '"--peek-manifest", url.path' '"--gms"\] \+ args' 'var args: \[String\] = \["--apk"'; do
  line=$(grep -nE "$flag" "$SRC" | head -1 | cut -d: -f1 || true)
  [ -n "$line" ] || {
    echo "FAIL case3: flow marker not found: $flag"
    exit 1
  }
  start=$((line > 400 ? line - 400 : 1))
  if [ -z "$(awk -v s="$start" -v e="$line" 'NR>=s && NR<=e' "$SRC" | grep 'runtimePath' || true)" ]; then
    echo "FAIL case3: no runtimePath use before flow $flag (line $line)"
    exit 1
  fi
done

# Cases 4-5 (behavior): staged canonical path for legacy and modern variants.
cat >"$TMP/main.swift" <<'SWIFT'
import Foundation
SWIFT
{
  sed -n '/^    func runtimePath()/,/^    }$/p' "$SRC"
  cat <<'SWIFT'
let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let mode = env["CASE_MODE"]!
let source = Bundle.main.bundleURL.appendingPathComponent("Contents")
let root = RuntimeInstall.stagedRoot
precondition(root.path.hasPrefix(env["HOME"]!), "refusing to stage outside temporary home")
try fm.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
try Data(mode.utf8).write(to: Paths.supportDir.appendingPathComponent("runtime-variant"))
let pair = ["Resources/macapk-runtime", "bin/macapk-elfexec"]
for rel in RuntimeInstall.requiredPayload.union(pair) {
    let file = source.appendingPathComponent(rel)
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("modern".utf8).write(to: file)
}
for rel in pair {
    try Data("legacy".utf8).write(to: source.appendingPathComponent(rel + "-legacy"))
}
guard let first = runtimePath() else { print("FAIL \(mode): runtimePath nil"); exit(1) }
let expected = root.appendingPathComponent("Resources/macapk-runtime").path
guard first == expected else { print("FAIL \(mode): \(first) != \(expected)"); exit(1) }
guard !first.contains("-legacy"), !first.hasPrefix(source.path) else {
    print("FAIL \(mode): returned in-bundle or -legacy path \(first)"); exit(1)
}
let want = mode == "legacy" ? "legacy" : "modern"
guard try Data(contentsOf: URL(fileURLWithPath: first)) == Data(want.utf8) else {
    print("FAIL \(mode): staged bytes are not \(want)"); exit(1)
}
// Repeat calls (peek, gms, apk each call it) must agree.
for _ in 0..<3 { guard runtimePath() == first else { print("FAIL \(mode): unstable path"); exit(1) } }
print("PASS \(mode)")
SWIFT
} >>"$TMP/main.swift"

build() {
  for _ in 1 2 3; do
    swiftc "$ROOT/launcher/InstallCore.swift" "$TMP/main.swift" -o "$1" 2>"$TMP/err" && return 0
    grep -q 'modified during the build' "$TMP/err" || break
  done
  cat "$TMP/err"
  return 1
}

for mode in legacy modern; do
  H="$TMP/h-${mode:0:1}"
  APP="$H/Droidmac.app"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  build "$APP/Contents/MacOS/Droidmac"
  HOME="$H" CFFIXED_USER_HOME="$H" MACAPK_KEEP_BACKGROUND=1 MACAPK_RUNTIME_ROOT="" \
    MACAPK_CANONICAL_APP="$APP" CASE_MODE="$mode" "$APP/Contents/MacOS/Droidmac"
done
echo "PASS: P2-RUNTIMEPATH cases"
