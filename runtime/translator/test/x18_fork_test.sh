#!/usr/bin/env bash
# A legacy guest fork is refused (EAGAIN + refusal line, no child); a modern guest
# fork still forks, and its child carries no x18 mark.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/probe.cpp" <<'CPP'
#include "x18_fork.h"
#include <cerrno>
#include <cstdio>
#include <sys/wait.h>
#include <unistd.h>
extern "C" pid_t __macapk_arm64_fork();
int main(int, char** argv) {
    const bool legacy = argv[1][0] == 'l';
    pid_t child = __macapk_arm64_fork();
    if (child < 0) {
        if (!legacy || errno != 11 || macapk_x18_guest_fork_child_unprotected.load()) return 1;
        printf("refused\n");
        return 0;
    }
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
        [[ $pid == refused ]]
        echo "[x18] guest fork refused on legacy variant (fork child would lose x18) pid=" >"$tmp/expected"
        sed -E 's/pid=[0-9]+$/pid=/' "$tmp/actual" >"$tmp/actual.norm"
        mv "$tmp/actual.norm" "$tmp/actual"
    fi
    diff "$tmp/expected" "$tmp/actual"
    echo "PASS: $variant guest fork"
done
