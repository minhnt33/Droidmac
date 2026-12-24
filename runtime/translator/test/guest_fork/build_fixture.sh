#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
OUT="$SCRIPT_DIR/build/fork_tls"

if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    roots=("$ANDROID_NDK_HOME")
else
    roots=("$HOME"/Library/Android/sdk/ndk/* /opt/homebrew/share/android-ndk /usr/local/share/android-ndk)
fi

# API 29 uses ELF TLS. Keep pthread_self() inside the loop even though
# bionic declares it const.
for root in "${roots[@]}"; do
    for cc in "$root"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android29-clang; do
        [[ -x "$cc" ]] || continue
        mkdir -p "$SCRIPT_DIR/build"
        "$cc" -std=c11 -O0 -Wall -Wextra "$SCRIPT_DIR/fork_tls.c" -o "$OUT"
        file "$OUT"
        exit 0
    done
done

echo "Android NDK compiler missing. Set ANDROID_NDK_HOME or run brew install --cask android-ndk." >&2
exit 1
