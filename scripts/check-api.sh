#!/usr/bin/env bash
# Calls the public methods of the JDK's classes with sample values, on the JVM
# and natively, and compares every answer. fixtures/api/samples.txt has the
# values and the classes, in groups.
#
#   scripts/check-api.sh [-O LEVEL] [GROUP...]      all groups without a name
#
# A call that takes long or uses up memory on the JVM is left out, and so is one
# whose answer changes from run to run. fixtures/api/differences.txt lists the
# members whose answers differ from the JVM's, each with the reason.
# SPACEBOUND names a compiler to use instead of the build of this checkout, and
# OUT a directory to keep the programs and their answers in.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

LEVEL=0
if [ "${1:-}" = -O ]; then
    LEVEL=$2
    shift 2
fi
FIXTURE=fixtures/api
COMPILER="${SPACEBOUND:-.build/release/spacebound}"
OUT="${OUT:-$(mktemp -d)}"
mkdir -p "$OUT/generator"
OUT=$(cd "$OUT" && pwd)
[ $# -gt 0 ] || set -- $(sed -n 's/^\[\(.*\)\]$/\1/p' "$FIXTURE/samples.txt" | grep -Ev '(samples|avoid|arguments)$')

export JAVA_TOOL_OPTIONS=
javac -d "$OUT/generator" "$FIXTURE/GenerateCalls.java" 2>&1 | { grep -v JAVA_TOOL_OPTIONS || true; }

# In an empty directory, since some calls make files.
empty() {
    rm -rf "$OUT/work"
    mkdir "$OUT/work"
    cd "$OUT/work"
}

# Ends a program that takes longer than five minutes. The whole check has an
# hour, and a program that hangs would use it up without a word.
limited() {
    perl -e 'alarm shift; exec @ARGV or die "cannot run $ARGV[0]\n"' 300 "$@"
}

run() { # CLASSES [JVM OPTION...]
    local classes=$1
    shift
    (empty && limited java -Xmx256m "$@" -cp "$classes" Calls 2>&1 >"$OUT/answers")
}

# Writes the program of a group without the calls in SKIPPED.
generate() { # GROUP
    local at="$OUT/$1"
    rm -rf "$at/source" "$at/classes"
    mkdir -p "$at/classes"
    # The JVM has hung here too, on a Mac.
    limited java -cp "$OUT/generator" GenerateCalls "$FIXTURE/samples.txt" "$1" "$at/source" "$at/skipped" 2>/dev/null ||
        limited java -cp "$OUT/generator" GenerateCalls "$FIXTURE/samples.txt" "$1" "$at/source" "$at/skipped" 2>/dev/null
    cp "$FIXTURE/Show.java" "$FIXTURE/Shapes.java" "$at/source/"
    limited javac -nowarn -d "$at/classes" "$at"/source/*.java 2>&1 | { grep "error" || true; }
}

status=0
for group in "$@"; do
    at="$OUT/$group"
    mkdir -p "$at"
    : >"$at/skipped"
    # A program ends at a call that does not come back, and names it.
    for _ in $(seq 20); do
        generate "$group"
        run "$at/classes" -Dunfit=1 >"$at/unfit" && ended=yes || ended=no
        grep -xE '>?[0-9]+' "$at/unfit" >>"$at/skipped" || true
        [ "$ended" = no ] || break
    done
    # The JVM itself can still hang in one of thousands of calls to its threads and locks, now and then. That call
    # cannot be compared, so it goes too, and the check says which one it is.
    answered=no
    for _ in $(seq 5); do
        generate "$group"
        run "$at/classes" >"$at/hung" && answered=yes && break
        echo "the JVM did not end in $group, once more" >&2
        cat "$at/hung" >&2
        grep -xE '>[0-9]+' "$at/hung" >>"$at/skipped" || true
    done
    if [ "$answered" = no ]; then
        echo "FAIL $group (the JVM)"
        status=1
        continue
    fi
    mv "$OUT/answers" "$at/once"

    if ! "$COMPILER" build --jdk "${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")}" \
        -O "$LEVEL" --main-class Calls -o "$at/calls" "$at/classes" >"$at/build" 2>&1; then
        echo "FAIL $group (build)"
        grep -v '^clang: warning' "$at/build" | head -20
        status=1
        continue
    fi
    ended=0
    (empty && limited "$at/calls" >"$at/native" 2>"$at/errors") || ended=$?
    # After the native program, so that an hour that ends in between changes this answer too.
    if run "$at/classes" >"$at/hung" || run "$at/classes" >"$at/hung"; then
        mv "$OUT/answers" "$at/jvm"
    else
        echo "the JVM did not end in $group after the native program, so its first answers count" >&2
        cat "$at/hung" >&2
        cp "$at/once" "$at/jvm"
    fi
    python3 -I "$FIXTURE/compare.py" "$group" "$at/once" "$at/jvm" "$at/native" "$FIXTURE/differences.txt" || status=1
    if [ "$ended" != 0 ]; then
        echo "FAIL $group (exit code $ended)"
        tail -20 "$at/errors"
        status=1
    fi
done
exit $status
