#!/bin/bash
# P3-OVERLAY-PALETTE host test: the AppKit-free serializer (overlay_model.h)
# feeds the Java v2 parser + control builders. Set MACAPK_JAVA_CLASSES to a full
# runtime javac output dir to skip the (slower) sourcepath compile.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
mkdir -p /tmp/w13t
out="$(mktemp -d /tmp/w13t/ovpal.XXXX)"
clang++ -std=c++17 -Wall -Wextra -Werror -I"$here/../../src" -o "$out/contract" "$here/contract.cpp"
"$out/contract" >"$out/profiles.txt"
jar="$root/thirdparty/apache-http-legacy/org.apache.http.legacy.jvm.jar"
if [ -n "${MACAPK_JAVA_CLASSES:-}" ]; then
  cp="$MACAPK_JAVA_CLASSES:$jar"
  sp=()
else
  cp="$jar"
  sp=(-sourcepath "$root/runtime/java")
fi
javac -nowarn -d "$out/cls" --release 21 -Xlint:-options -cp "$cp" ${sp[@]+"${sp[@]}"} "$root/runtime/java/test/OverlayModelJsonTest.java"
MACAPK_LOG_LEVEL=9 java -cp "$out/cls:$cp" com.macapk.loader.OverlayModelJsonTest <"$out/profiles.txt"
