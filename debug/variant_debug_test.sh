#!/bin/bash
# The helpers share code, so comparing __TEXT alone cannot catch a swapped SDK.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export MACAPK_CANONICAL_APP="$TMP/Dev App.app" AB_SCRATCH_ROOT="$TMP/scratch"
C="$MACAPK_CANONICAL_APP/Contents"
BIN="$TMP/runtime/build/bin"
mkdir -p "$C/Resources/jre" "$C/bin" "$BIN" "$TMP/debug"
cp "$ROOT/debug/staleness.sh" "$TMP/debug/"
echo jdk.management > "$C/Resources/jre/release"
echo JAVA_ID=abc > "$TMP/runtime/build/build-id.txt"
cp "$TMP/runtime/build/build-id.txt" "$C/Resources/"
images=(Resources/macapk-runtime Resources/macapk-runtime-legacy bin/macapk-elfexec bin/macapk-elfexec-legacy)
for i in "${!images[@]}"; do
    rel="${images[$i]}"
    if [ "$rel" = bin/macapk-elfexec-legacy ]; then
        vtool -set-build-version macos 15.0 12.0 -replace -output "$C/$rel" "$C/bin/macapk-elfexec"
    else
        echo "int main(void) { return $i; }" > "$TMP/main.c"
        clang "$TMP/main.c" -o "$C/$rel"
    fi
    codesign --force --options runtime --sign - --entitlements "$ROOT/runtime/scripts/jit-entitlements.plist" "$C/$rel"
    cp "$C/$rel" "$BIN/"
done
ditto "$MACAPK_CANONICAL_APP" "$TMP/Dist.app"

check_all() {
    local output rel
    output="$("$@")" || { echo "$output"; return 1; }
    for rel in "${images[@]}"; do
        grep -E "$rel([ )]|$)" <<< "$output" > /dev/null || { echo "$output"; echo "Not checked: $rel"; return 1; }
    done
}

# A bad legacy signature must fail both bundle audits without affecting single-file checks.
ent="$ROOT/debug/entitlements_check.sh"
parity="$ROOT/debug/dist_parity.sh"
check_all "$ent"
check_all "$parity" "$MACAPK_CANONICAL_APP" "$TMP/Dist.app"
for app in "$MACAPK_CANONICAL_APP" "$TMP/Dist.app"; do
    mv "$app/Contents/Resources/macapk-runtime-legacy" "$app/Contents/Resources/omitted"
done
if "$parity" "$MACAPK_CANONICAL_APP" "$TMP/Dist.app" > /dev/null; then echo "Accepted two incomplete bundles"; exit 1; fi
for app in "$MACAPK_CANONICAL_APP" "$TMP/Dist.app"; do
    mv "$app/Contents/Resources/omitted" "$app/Contents/Resources/macapk-runtime-legacy"
done
codesign --force --sign - "$C/bin/macapk-elfexec-legacy"
"$ent" "$C/bin/macapk-elfexec" > /dev/null
if "$ent" > /dev/null; then echo "Accepted missing legacy entitlements"; exit 1; fi
cp "$C/bin/macapk-elfexec-legacy" "$TMP/Dist.app/Contents/bin/"
cp "$BIN/macapk-elfexec-legacy" "$C/bin/"
if "$parity" "$MACAPK_CANONICAL_APP" "$TMP/Dist.app" > /dev/null; then echo "Accepted invalid dist"; exit 1; fi

# Even if helper metadata looks fresh, the two canonical files must come from one pair.
stage="$TMP/Shared Runtime"
mkdir -p "$stage/Resources" "$stage/bin"
cat > "$C/bin/macapk-installhelper" <<EOF
#!/bin/bash
[[ "\$*" = "runtime-status --json" ]] || exit 2
echo '{"installed":"true","stale":"false","stagedRoot":"$stage","buildId":"JAVA_ID=abc"}'
EOF
chmod +x "$C/bin/macapk-installhelper"
staleness="$TMP/debug/staleness.sh"
expect_stale() {
    local output rc=0
    output="$("$staleness")" || rc=$?
    [[ "$rc" = 1 && "$output" == *"$1"* ]] || { echo "$output"; echo "Expected stale: $1"; return 1; }
}
for suffix in "" "-legacy"; do
    for rel in Resources/macapk-runtime bin/macapk-elfexec; do
        cp "$C/$rel$suffix" "$stage/$rel"
    done
    check_all "$staleness"
done
cp "$C/bin/macapk-elfexec" "$stage/bin/"
expect_stale "staged Resources/macapk-runtime and bin/macapk-elfexec"
cp "$C/Resources/macapk-runtime" "$stage/Resources/"

# Re-signing preserves code, but substituting the modern helper must be stale.
cp "$TMP/Dist.app/Contents/bin/macapk-elfexec-legacy" "$C/bin/"
check_all "$staleness"
cp "$C/bin/macapk-elfexec" "$C/bin/macapk-elfexec-legacy"
expect_stale "bin/macapk-elfexec-legacy code or build stamp differs"
cp "$BIN/macapk-elfexec-legacy" "$C/bin/"
mkdir -p "$TMP/runtime/build/native" "$TMP/runtime/translator/build"
echo 'set(MACAPK_RUNTIME_SOURCES main.cpp)' > "$TMP/runtime/CMakeLists.txt"
echo 'add_executable(macapk-elfexec elfexec_main.cpp)' > "$TMP/runtime/translator/CMakeLists.txt"
for target in macapk-runtime macapk-elfexec; do
    touch -t 200001010000 "$BIN/$target-legacy"
    if [ "$target" = macapk-runtime ]; then
        built="$TMP/runtime/build/native/$target"
        src="$TMP/runtime/main.cpp"
    else
        built="$TMP/runtime/translator/build/$target"
        src="$TMP/runtime/translator/elfexec_main.cpp"
    fi
    touch -t 200101010000 "$built"
    expect_stale "bin/$target-legacy older than the cmake output"
    touch -t 199901010000 "$built"
    touch -t 200101010000 "$src"
    expect_stale "bin/$target-legacy predates edited source"
    touch -r "$BIN/$target" "$BIN/$target-legacy"
done
check_all "$staleness"
echo "PASS: variant entitlements, dist parity and staleness"
