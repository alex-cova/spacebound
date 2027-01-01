#!/usr/bin/env bash
# Which class and file a Spring Boot jar gives when its libraries or releases
# have several: compares native programs with `java -jar`, which goes by the
# order of the jar's entries and by the release of the JDK.
# Usage: scripts/check-nested-jars.sh
# Needs javac, java and python3, and downloads Spring Boot's loader once.
# JDKS lists the Java homes to check (default: that of `java` on PATH).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
OUT=$SB_CHECK_TMP/spacebound-nested-jars
LOADER=$OUT/spring-boot-loader-4.0.11.jar
LOADER_SHA256=402ca77776d3364ce410ebed1263523da9567fd4597e986917a7ecdc0f0cbd1a

command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }
JDKS=${JDKS:-$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')}

sb_build
mkdir -p "$OUT"
[ -f "$LOADER" ] || curl -fsSL -o "$LOADER" \
  https://repo1.maven.org/maven2/org/springframework/boot/spring-boot-loader/4.0.11/spring-boot-loader-4.0.11.jar
echo "$LOADER_SHA256  $LOADER" | shasum -a 256 -c - >/dev/null || { echo "the loader jar is not the pinned one"; exit 1; }

fail=0
for JAVA_HOME in $JDKS; do
  release=$(sed -n 's/^JAVA_VERSION="\([0-9]*\).*/\1/p' "$JAVA_HOME/release")
  sb_require_platform_classes
  rm -rf "$OUT/$release"
  python3 -I fixtures/nested-jars/make.py "$OUT/$release" "$JAVA_HOME" "$LOADER"
  for jar in ab-idx-ba ba-idx-ab; do
    base=$OUT/$release/$jar
    "$JAVA_HOME/bin/java" -jar "$base.jar" >"$base.want"
    # The loader goes by the order of the jar's entries, not by classpath.idx,
    # which lists them the other way round. See docs/spring.md.
    grep -qx "class lib-${jar:0:1}" "$base.want" || { echo "FAIL $jar, Java $release: the loader's order changed"; fail=1; }
    # Both jars use one cache: what one build left must not decide the other's.
    if "$SPACEBOUND" build --cache-dir "$OUT/$release/cache" --jdk "$JAVA_HOME" --reflection=app --missing-classes=runtime \
      -o "$base" "$base.jar" >"$base.log" 2>&1 && "$base" >"$base.got" 2>&1 && diff -u "$base.want" "$base.got"; then
      echo "ok $jar, Java $release"
    else
      echo "FAIL $jar, Java $release"; tail -20 "$base.log"; fail=1
    fi
  done
done
[ "$fail" = 0 ] && echo "NESTED JARS PASSED" || { echo "NESTED JARS FAILED"; exit 1; }
