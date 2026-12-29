#!/usr/bin/env bash
# Regression test for JAVA-001: JDK 21 builds differ in sun.nio.fs internals.
# Oracle's 21.0.11 has no UnixFileAttributes.st_birthtime_nsec, an access0
# that throws instead of returning the errno, and an exists0 native.
# Builds Attrs (exists, notExists, readAttributes, PosixFileAttributes, JAXP)
# and Created (creationTime) with each JDK given, and compares with its JVM.
#
# Usage: run.sh <spacebound> <JAVA_HOME>...
# Exit status: 0 when every program builds and prints what the JVM prints.
set -u
SB=${1:?usage: run.sh <spacebound> <JAVA_HOME>...}; shift
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sb-jdk-builds.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
printf 'hello attrs\n' > probe.txt
chmod 640 probe.txt
fail=0
for J in "$@"; do
  tag=$(grep -E '^(IMPLEMENTOR|JAVA_RUNTIME_VERSION)=' "$J/release" | cut -d'"' -f2 | paste -sd' ' -)
  for P in Attrs Created; do
    rm -rf cls && mkdir cls
    "$J/bin/javac" --release 21 -d cls "$HERE/$P.java"
    expected=$("$J/bin/java" -cp cls "$P" probe.txt 2>&1)
    if ! "$SB" build --jdk "$J" --main-class "$P" -o app cls > build.log 2>&1; then
      echo "FAIL $tag $P: build failed"; grep -v '^spacebound: warning' build.log | head -3; fail=1; continue
    fi
    actual=$(./app probe.txt 2>&1)
    if [ "$actual" = "$expected" ]; then echo "ok   $tag $P"; else echo "FAIL $tag $P"; diff <(echo "$expected") <(echo "$actual"); fail=1; fi
  done
done
exit $fail
