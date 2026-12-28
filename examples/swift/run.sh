#!/usr/bin/env bash
# Compiles java/ to the Swift package TextTools, and runs App, which uses it.
# Needs swift, clang and a JDK 21 with jmods.
set -euo pipefail
cd "$(dirname "$0")"
SPACEBOUND=${SPACEBOUND:-../../.build/release/spacebound}

mkdir -p classes
javac -g -d classes java/com/example/*.java
"$SPACEBOUND" swift --name TextTools --export com.example.Text --export com.example.Index classes
swift run --package-path App -c release App
