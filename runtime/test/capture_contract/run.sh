#!/bin/bash
# P3-CAPTURE contract host test: compiles against runtime/src/macapk/pointer_capture.h only.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/capcon.XXXX)"
clang++ -std=c++17 -Wall -Wextra -Werror -I"$here/../../src" -o "$out/contract" "$here/contract.cpp"
"$out/contract"
