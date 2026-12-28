#!/bin/bash
# Compiles runtime/java, for java.base, and the directories with the name of another module to runtime/classes. Run it
# with JDK 21 after a change to those sources. With --check, it only tells whether the classes are current.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
compile() {
    find "$2" -name '*.java' -print0 | sort -z | xargs -0 javac -g:source,lines -nowarn -Xlint:-options \
        --patch-module "$1=$2" -d "$OUT"
}
compile java.base runtime/java
compile java.management runtime/java.management
compile jdk.management runtime/jdk.management
compile jdk.security.auth runtime/jdk.security.auth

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
