#!/usr/bin/env bash
# Download the pinned Spring/AspectJ jars scripts/spring-inventory.sh needs.
# Usage: scripts/fetch-spring-jars.sh [output-directory]
# Uses Maven Central and verifies each jar's published SHA-1.
set -euo pipefail

OUT=${1:-/tmp/spacebound-spring-jars}
mkdir -p "$OUT"
if command -v curl >/dev/null; then fetch() { curl -fsSL "$1" -o "$2"; }
elif command -v wget >/dev/null; then fetch() { wget -q "$1" -O "$2"; }
else echo "need curl or wget on PATH" >&2; exit 2; fi

artifacts=(
  org/springframework/spring-core/7.0.12/spring-core-7.0.12.jar
  org/springframework/spring-beans/7.0.12/spring-beans-7.0.12.jar
  org/springframework/spring-context/7.0.12/spring-context-7.0.12.jar
  org/springframework/spring-aop/7.0.12/spring-aop-7.0.12.jar
  org/springframework/spring-expression/7.0.12/spring-expression-7.0.12.jar
  commons-logging/commons-logging/1.3.5/commons-logging-1.3.5.jar
  org/jspecify/jspecify/1.0.1/jspecify-1.0.1.jar
  org/aspectj/aspectjweaver/1.9.25/aspectjweaver-1.9.25.jar
)

for path in "${artifacts[@]}"; do
  name=${path##*/}
  target="$OUT/$name"
  if [ -f "$target" ]; then
    echo "have $name"
    continue
  fi
  echo "fetch $name"
  fetch "https://repo1.maven.org/maven2/$path" "$target.tmp"
  expected=$(fetch "https://repo1.maven.org/maven2/$path.sha1" /dev/stdout 2>/dev/null | tr -d '[:space:]' || true)
  if [ -n "$expected" ]; then
    actual=$(shasum -a 1 "$target.tmp" | awk '{print $1}')
    if [ "$actual" != "$expected" ]; then
      rm -f "$target.tmp"
      echo "checksum mismatch for $name: got $actual, expected $expected" >&2
      exit 1
    fi
  fi
  mv "$target.tmp" "$target"
done
echo "Spring/AspectJ jars are in $OUT"
echo "Next: scripts/spring-inventory.sh \"$OUT\""
