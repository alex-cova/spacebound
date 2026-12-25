#!/bin/bash
# Compiles runtime/java to runtime/classes. Run it with JDK 21 after a change
# to those sources. With --check, it only tells whether the classes are current.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
find runtime/java -name '*.java' -print0 | sort -z | xargs -0 javac -g:source,lines -nowarn -Xlint:-options \
    --patch-module java.base=runtime/java -d "$OUT"

if [ "${1:-}" = "--check" ]; then
    diff -r "$OUT" runtime/classes || {
        echo "runtime/classes does not match runtime/java. Run scripts/build-runtime-classes.sh" >&2
        exit 1
    }
    echo "runtime/classes matches its sources"
    exit
fi
mkdir -p runtime/classes
find runtime/classes -name '*.class' -delete
cp -R "$OUT/." runtime/classes/
