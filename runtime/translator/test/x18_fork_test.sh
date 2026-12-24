#!/usr/bin/env bash
# A guest fork must mark only the legacy child, never its parent or a modern child.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/probe.cpp" <<'CPP'
#include "x18_fork.h"
#include <cstdio>
#include <sys/wait.h>
#include <unistd.h>
extern "C" pid_t __macapk_arm64_fork();
int main(int, char** argv) {
    const bool legacy = argv[1][0] == 'l';
    pid_t child = __macapk_arm64_fork();
    if (child < 0) return 1;
    if (!child) _exit(macapk_x18_guest_fork_child_unprotected.load() == legacy ? 0 : 3);
    if (macapk_x18_guest_fork_child_unprotected.load()) return 4;
    int status;
    if (waitpid(child, &status, 0) != child || !WIFEXITED(status) || WEXITSTATUS(status))
        return 2;
    printf("%d\n", child);
}
CPP
clang++ -std=c++17 -I"$here/../src" "$tmp/probe.cpp" "$here/../src/bionic_shim_forkwatch.cpp" -o "$tmp/modern"
vtool -set-build-version macos 15.0 12.0 -replace -output "$tmp/legacy" "$tmp/modern"
codesign -f -s - "$tmp/legacy"
export MACAPK_FORK_WATCHER=0
for variant in legacy modern; do
    pid=$("$tmp/$variant" "$variant" 2>"$tmp/actual")
    : >"$tmp/expected"
    if [[ $variant == legacy ]]; then
        echo "[x18] guest fork child: x18 unprotected (legacy variant) pid=$pid" >"$tmp/expected"
    fi
    diff "$tmp/expected" "$tmp/actual"
    echo "PASS: $variant guest fork"
done
