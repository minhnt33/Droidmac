#!/bin/bash
# Verify a built/installed Mac.apk runtime carries EVERY entitlement it needs.
#
# Why this exists: on 2026-08-21 the release path (scripts/build_dist.sh) was
# found signing macapk-runtime with launcher/MacApk.entitlements, which lacks
# com.apple.security.custom-x18-abi-toggle. codesign --force --entitlements
# REPLACES the blob, so a shipped DMG would have had no x18 preservation and no
# mic/camera -- with no error at sign time or launch time. Nothing in
# doctor.sh, staleness.sh or audit_bundle_deps.sh checked entitlements at all.
#
# Usage: debug/entitlements_check.sh [path-to-binary]
# Without a path, audit both guest pairs in MACAPK_CANONICAL_APP.
set -uo pipefail
REQUIRED=(
  com.apple.security.cs.allow-jit
  com.apple.security.cs.allow-unsigned-executable-memory
  com.apple.security.custom-x18-abi-toggle
  com.apple.security.cs.disable-library-validation
  com.apple.security.device.audio-input
  com.apple.security.device.camera
  com.apple.security.personal-information.location
  com.apple.security.device.bluetooth
)
# AMFI kills hardened ad-hoc binaries carrying this key on macOS 15.8,
# even if the public toggle is also present. Check both codesign formats.
PRIVATE_KEY=com.apple.private.custom-x18-abi

check_binary() {
  local bin="$1" got k rc=0
  [ -f "$bin" ] || { echo "FAIL: no such binary: $bin"; return 1; }
  got=$(codesign -d --entitlements - "$bin") || {
    echo "FAIL: cannot read entitlements: $bin" >&2
    return 1
  }
  if [[ "$got" == *"<key>$PRIVATE_KEY</key>"* || \
        "$got"$'\n' == *"[Key] $PRIVATE_KEY"$'\n'* ]]; then
    echo "  FORBIDDEN $PRIVATE_KEY"
    rc=1
  fi
  for k in "${REQUIRED[@]}"; do
    if grep -q "$k" <<<"$got"; then echo "  ok      $k"
    else echo "  MISSING $k"; rc=1; fi
  done
  [ $rc -eq 0 ] && echo "ENTITLEMENTS OK  ($bin)" \
    || echo "ENTITLEMENTS INVALID ($bin) -- see debug/entitlements_check.sh header"
  return "$rc"
}

if [ -n "${1:-}" ]; then
  check_binary "$1"
  exit $?
fi

contents="${MACAPK_CANONICAL_APP:-/Applications/Droidmac.app}/Contents"
rc=0
for suffix in "" "-legacy"; do
  check_binary "$contents/Resources/macapk-runtime$suffix" || rc=1
done
# Translator-free bundles omit both elfexec helpers; a partial pair still fails.
if [ -f "$contents/bin/macapk-elfexec" ] || [ -f "$contents/bin/macapk-elfexec-legacy" ]; then
  for suffix in "" "-legacy"; do
    check_binary "$contents/bin/macapk-elfexec$suffix" || rc=1
  done
fi
exit "$rc"
