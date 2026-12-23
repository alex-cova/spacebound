#!/usr/bin/env bash
# Build features.jar — catalogue of Java language features for compiler testing.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v jar >/dev/null || { echo "need jar on PATH"; exit 2; }

SRC=fixtures/features/src
OUT=fixtures/features/build
JAR=features.jar

rm -rf "$OUT"
mkdir -p "$OUT"

javac --release 21 -d "$OUT" \
  "$SRC"/feature/*.java \
  "$SRC"/feature/probe/*.java

jar cfe "$JAR" feature.Main -C "$OUT" .
echo "wrote $(pwd)/$JAR ($(jar tf "$JAR" | wc -l | tr -d ' ') entries)"