#!/usr/bin/env bash
# A same-size SDK restamp must invalidate the installed stand-in on the next launch.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

cat > main.cpp <<'CPP'
#include "macapk/apk_native_exec.h"
#include <filesystem>
#include <fstream>
#include <mach-o/loader.h>

// Keep every byte except LC_BUILD_VERSION.sdk fixed, including the command size.
void write_helper(const char* path, uint32_t sdk) {
    const build_version_command build{LC_BUILD_VERSION, sizeof(build_version_command),
                                      PLATFORM_MACOS, 15u << 16, sdk, 0};
    const mach_header_64 header{MH_MAGIC_64, CPU_TYPE_ARM64, 0, MH_EXECUTE, 1, sizeof(build), 0, 0};
    std::ofstream out(path, std::ios::binary);
    out.exceptions(std::ios::failbit | std::ios::badbit);
    out.write(reinterpret_cast<const char*>(&header), sizeof(header));
    out.write(reinterpret_cast<const char*>(&build), sizeof(build));
    // Exercise multiple comparison blocks before the rebuild's differing last byte.
    const char payload[16384] = {};
    out.write(payload, sizeof(payload));
    out.close();
}

int main(int argc, char**) {
    if (argc == 2) {
        write_helper("lib/arm64/libguest.so", 26u << 16);
        write_helper("bin/macapk-elfexec", 12u << 16);
    }
    if (std::filesystem::file_size("bin/macapk-elfexec") !=
        std::filesystem::file_size("lib/arm64/libguest.so")) return 2;
    return macapk::ReconcileApkNativeExecutables("lib", "bin", "", "") == 1 ? 0 : 1;
}
CPP
clang++ -std=c++17 -I"$ROOT/runtime/include" main.cpp "$ROOT/runtime/src/apk_native_exec.cpp" -o reconcile
mkdir -p bin lib/arm64 lib/.macapk-elfexec/arm64
: > bin/libmacapk-bionic-shim.dylib
printf '\177ELF' > lib/.macapk-elfexec/arm64/libguest.so
export MACAPK_ELFEXEC=1
helper=bin/macapk-elfexec
visible=lib/arm64/libguest.so

./reconcile setup
cmp "$helper" "$visible"

# A rebuild can change bytes beyond the load commands without changing SDK or size.
printf A >> "$visible"
printf B >> "$helper"
./reconcile
cmp "$helper" "$visible"

# Hold the inode so an unnecessary remove/copy cannot pass via inode reuse.
ln "$visible" installed
./reconcile
[[ "$visible" -ef installed ]] || { echo "FAIL: identical helper was replaced"; exit 1; }
echo "PASS: elfexec SDK flip, same-SDK rebuild and identical helper reuse"
