#!/usr/bin/env bash
# Spring's ahead-of-time processing: builds fixtures/aot with no options for Spring, on Boot 4.0 and 3.5, and
# compares with `java -Dspring.aot.enabled=true -jar`. Also what --spring-aot does without the generated code.
# Usage: scripts/check-spring-aot.sh
# Needs javac, java, Maven and its repository, and python3. PORT is the port of the runs.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
export PORT=${PORT:-18094}
OUT=$SB_CHECK_TMP/spacebound-spring-aot
command -v mvn >/dev/null || { echo "need mvn on PATH"; exit 2; }
sb_build
rm -rf "$OUT"; mkdir -p "$OUT"

fail=0
no() { echo "FAIL $*"; fail=1; }
# jar NAME POM [maven options...]: builds fixtures/aot and keeps the jar as $OUT/NAME.jar.
jar() {
  local name=$1 pom=$2 target=target; shift 2
  [ "$pom" = pom.xml ] || target=target-3.5
  mvn -q -B -f "fixtures/aot/$pom" "$@" clean package >"$OUT/mvn-$name.log" 2>&1 || { tail -20 "$OUT/mvn-$name.log"; exit 1; }
  cp "fixtures/aot/$target/aot.jar" "$OUT/$name.jar"
}
# same NAME JAR [VAR=value...]: the application of JAR answers natively as on the JVM, in this environment.
same() {
  local name=$1 jar=$2; shift 2
  env "$@" DETECT=1 SB_CHECK_TMP="$OUT/$name" APP_JAR="$jar" SPACEBOUND="$SPACEBOUND" scripts/check-app.sh aot \
    >"$OUT/$name.log" 2>&1 && echo "ok $name: $(sed -n 's/^ok aot: //p' "$OUT/$name.log")" || { no "$name"; tail -30 "$OUT/$name.log"; }
}

# A profile that the processing ran with, then the default one.
jar formal pom.xml -Dspring-boot.aot.jvmArguments=-Dspring.profiles.active=formal
unzip -p "$OUT/formal.jar" BOOT-INF/classes/com/example/aot/Settings__BeanDefinitions.class | grep -aq formal ||
  no "the processing did not run with the formal profile"
jar boot40 pom.xml
jar boot35 pom-3.5.xml
same boot-4.0 "$OUT/boot40.jar"
same boot-3.5 "$OUT/boot35.jar"
same profile-of-the-build "$OUT/formal.jar" SPRING_PROFILES_ACTIVE=formal
# Properties are read when the program starts, whatever the processing saw.
same overrides "$OUT/boot40.jar" SPRING_APPLICATION_JSON='{"app":{"greeting":"Howdy","limit":3,"tags":["x"]}}'

# says NAME TEXT [options...]: a build that must fail, with TEXT in what it says.
says() {
  local name=$1 text=$2; shift 2
  if "$SPACEBOUND" build -o "$OUT/$name" "$@" >"$OUT/$name.log" 2>&1; then
    no "$name: built"
  elif grep -qF -e "$text" "$OUT/$name.log"; then
    echo "ok $name"
  else
    no "$name: another message"; grep -i error "$OUT/$name.log" | sed -n 1,5p | cut -c1-300
  fi
}
# report NAME EXPRESSION: what the statistics of the build say of Spring.
report() {
  python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1])); s=r["spring_aot"]; m=r["reachability_metadata"]
sys.exit(not eval(sys.argv[2]))' \
    "$OUT/$1.json" "$2" && echo "ok $1" || no "$1: $(cat "$OUT/$1.json" | head -c 300)"
}

# The same application without what the processing generated.
cp "$OUT/boot40.jar" "$OUT/plain.jar"
zip -q -d "$OUT/plain.jar" 'BOOT-INF/classes/*__*'
says missing "--spring-aot=enabled, but no input has" --spring-aot=enabled "$OUT/plain.jar"
# A manifest that promises the code.
mkdir -p "$OUT/claim" && printf 'Spring-Boot-Native-Processed: true\n' >"$OUT/claim/manifest"
cp "$OUT/plain.jar" "$OUT/claimed.jar"
"${JAVA_HOME:+$JAVA_HOME/bin/}jar" --update --file "$OUT/claimed.jar" --manifest "$OUT/claim/manifest"
says incomplete "says that Spring processed the application ahead of time" "$OUT/claimed.jar"
mkdir -p "$OUT/broken" && echo '[{' >"$OUT/broken/reflect-config.json"
says malformed "broken!reflect-config.json is not valid JSON" --reflection-config "$OUT/broken" "$OUT/boot40.jar"

enabled="s['active'] and s['bean_definition_classes'] > 0 and s['generated_proxy_classes'] > 0"
enabled+=" and s['reflection'] == 'app' and s['reflection_chosen_by'] == 'command line'"
enabled+=" and s['generated']['initializers'] and s['generated']['bean_definitions']"
enabled+=" and m['requirements']['reflection_types'] > 0 and m['requirements']['resource_patterns'] > 0"
enabled+=" and m['requirements']['proxies'] > 0 and m['unsupported']['lazy associations'] > 0"
for case in "enabled:$OUT/boot40.jar:$enabled" \
  "disabled:$OUT/boot40.jar:not s['active']" "auto:$OUT/plain.jar:not s['active']"; do
  IFS=: read -r mode file expected <<<"$case"
  name=stats-$mode
  "$SPACEBOUND" build -o "$OUT/$name" --spring-aot="$mode" --reflection=app --missing-classes=runtime \
    --stats-json "$OUT/$name.json" "$file" >"$OUT/$name.log" 2>&1 || { no "$name does not build"; continue; }
  report "$name" "$expected"
done
# What the build says of the metadata, and that detection chose the options of a build without them.
grep -q "spacebound: Spring AOT metadata: [1-9]" "$OUT/stats-enabled.log" && echo "ok summary line" || no "no summary line"
"$SPACEBOUND" build -o "$OUT/detected" --stats-json "$OUT/detected.json" "$OUT/boot40.jar" >"$OUT/detected.log" 2>&1 &&
  report detected "s['reflection'] == 'app' and s['reflection_chosen_by'] == 'detection' and s['missing_classes'] == 'runtime'" ||
  no "detected does not build"
# The lazy association of an entity is one that a native program cannot stand in for.
grep -qF "cannot make lazy proxies" "$OUT/stats-enabled.log" && echo "ok lazy-proxy warning" || no "no lazy-proxy warning"

# One cache through changes of the metadata, the mode and the beans: every build gives the bytes of one that
# starts with an empty cache.
# step NAME JAR [options...]
step() {
  local name=$1 file=$2; shift 2
  rm -rf "$OUT/cold"; mkdir -p "$OUT/step" "$OUT/kept"
  if ! "$SPACEBOUND" build -o "$OUT/step/app" --cache-dir "$OUT/warm" --verify-reachability --verify-module-index \
    --reflection=app --missing-classes=runtime "$@" "$file" >"$OUT/step-$name.log" 2>&1; then
    no "cache $name does not build"; grep -i error "$OUT/step-$name.log" | sed -n 1,5p | cut -c1-300; return
  fi
  cp "$OUT/step/app" "$OUT/kept/$name"
  "$SPACEBOUND" build -o "$OUT/step/app" --cache-dir "$OUT/cold" --reflection=app --missing-classes=runtime \
    "$@" "$file" >"$OUT/step-$name-cold.log" 2>&1 || { no "cache $name does not build from nothing"; return; }
  cmp -s "$OUT/kept/$name" "$OUT/step/app" && echo "ok cache $name" || no "cache $name: other bytes than from nothing"
}
mkdir -p "$OUT/hint"
echo '[{"name": "java.util.zip.Adler32", "allDeclaredMethods": true}]' >"$OUT/hint/reflect-config.json"
step first "$OUT/boot40.jar"
step hint-added "$OUT/boot40.jar" --reflection-config "$OUT/hint"
step hint-removed "$OUT/boot40.jar"
step mode-disabled "$OUT/boot40.jar" --spring-aot=disabled
step mode-auto "$OUT/boot40.jar"
step other-beans "$OUT/formal.jar"
# The same bytes mean that the change did nothing, or that undoing it did not.
differ() { ! cmp -s "$OUT/kept/$1" "$OUT/kept/$2" && echo "ok $2 differs from $1" || no "$2 is the same as $1"; }
again() { cmp -s "$OUT/kept/$1" "$OUT/kept/$2" && echo "ok $2 is $1 again" || no "$2 differs from $1"; }
differ first hint-added
again first hint-removed
differ first mode-disabled
again first mode-auto
differ first other-beans

[ "$fail" = 0 ] && echo "SPRING AOT PASSED" || { echo "SPRING AOT FAILED"; exit 1; }
