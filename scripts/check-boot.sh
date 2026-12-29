#!/usr/bin/env bash
# The Beta application of fixtures/boot, an ordinary Spring Boot web program:
# build its jar with Maven, record what it answers on the JVM, build it
# natively, and compare. While it does not build, count what keeps it from it.
# Usage: scripts/check-boot.sh [build flags...]
# Needs Maven and its repository, so it is not in scripts/ci.sh.
# KEEP_JAR=1 uses the jar of an earlier run. PORT is the port of both runs.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
PORT=${PORT:-18080}
OUT=${OUT:-$SB_CHECK_TMP/spacebound-boot}
rm -rf "$OUT"; mkdir -p "$OUT/app"
JAR=fixtures/boot/target/beta.jar
[ -n "${KEEP_JAR:-}" ] && [ -f "$JAR" ] || mvn -q -B -f fixtures/boot/pom.xml clean package >"$OUT/mvn.log" 2>&1 || { tail -20 "$OUT/mvn.log"; exit 1; }
echo "jar: $(wc -c <"$JAR" | tr -d ' ') bytes, sha256 $(shasum -a 256 "$JAR" | cut -d' ' -f1)"

# ask METHOD PATH [BODY]: the status and the body of one answer.
ask() {
  echo "$1 $2 ${3:-}"
  curl -s -m 10 -X "$1" ${3:+-H 'Content-Type: application/json' -d "$3"} -w '\n%{http_code} %{content_type}\n' "http://127.0.0.1:$PORT$2" |
    sed -E 's/"timestamp":"[^"]*"/"timestamp":"-"/'
}
questions() {
  ask GET /greeting; ask GET '/greeting?name=Ada'; ask GET /shop
  ask POST /orders '{"customer":"Ada","items":["bread","tea"]}'
  ask POST /orders '{"customer":"Grace","items":["milk"]}'
  ask GET /orders/1; ask GET /orders/99; ask GET /orders
  ask POST /orders '{"customer":"Ada","items":["a","b","c","d"]}'
  ask POST /orders '{"customer":'; ask GET /nothing; ask DELETE /orders/1
  # Thirty orders at the same time get thirty numbers.
  seq 30 | xargs -P 10 -I{} curl -s -m 10 -H 'Content-Type: application/json' -d '{"customer":"many","items":["x"]}' "http://127.0.0.1:$PORT/orders" >"$1.many"
  ask GET /orders | grep -o '"customer"' | wc -l
}
# answers NAME PROFILE COMMAND...: start it, ask, and stop it with SIGTERM.
answers() {
  local name=$1 profile=$2 status=0; shift 2
  SPRING_PROFILES_ACTIVE=$profile SERVER_PORT=$PORT "$@" >"$OUT/$name.log" 2>&1 & local pid=$!
  for _ in $(seq 100); do
    curl -s -o /dev/null -m 1 "http://127.0.0.1:$PORT/shop" && break
    kill -0 $pid 2>/dev/null || break
    sleep 0.2
  done
  questions "$OUT/$name" >"$OUT/$name.out" 2>&1 || true
  kill -TERM $pid 2>/dev/null || true
  wait $pid || status=$?
  echo "exit $status" >>"$OUT/$name.out"
}
for profile in "" formal; do
  answers "jvm-${profile:-default}" "$profile" java -Dspring.aot.enabled=true -jar "$JAR"
  grep -q '^201 ' "$OUT/jvm-${profile:-default}.out" || { echo "the JVM run failed"; tail -20 "$OUT/jvm-${profile:-default}.log"; exit 1; }
done
echo "ok on the JVM"

# The JVM gets this as an option. A native program has no such options, so
# Spring reads it from a file.
echo 'spring.aot.enabled=true' >"$OUT/app/spring.properties"
if [ -n "${BOOT_BINARY:-}" ]; then
  cp "$BOOT_BINARY" "$OUT/beta"
fi
if [ -n "${BOOT_BINARY:-}" ] || "$SPACEBOUND" build -o "$OUT/beta" --missing-classes=runtime --reflection=app "$@" \
  "$OUT/app" "$JAR" >"$OUT/build.log" 2>&1; then
  fail=0
  for profile in "" formal; do
    name=${profile:-default}
    answers "native-$name" "$profile" "$OUT/beta"
    if diff "$OUT/jvm-$name.out" "$OUT/native-$name.out" &&
        python3 - "$OUT/jvm-$name.many" "$OUT/native-$name.many" <<'PYTHON'
import json
import pathlib
import sys

def orders(path):
    text = pathlib.Path(path).read_text()
    decoder = json.JSONDecoder()
    results = []
    while text:
        order, end = decoder.raw_decode(text)
        results.append(order)
        text = text[end:].lstrip()
    results.sort(key=lambda order: order["id"])
    if [order["id"] for order in results] != list(range(3, 33)):
        sys.exit("Expected 30 distinct concurrent order IDs")
    return results

if orders(sys.argv[1]) != orders(sys.argv[2]):
    sys.exit("Concurrent order responses differ")
PYTHON
    then echo "ok natively, profile $name"; else
      echo "FAIL natively, profile $name"; tail -20 "$OUT/native-$name.log"; fail=1
    fi
  done
  # The larger applications, unless this run has flags of its own.
  [ $# -gt 0 ] || SPACEBOUND=$SPACEBOUND scripts/check-app.sh clinic office post || fail=1
  exit $fail
fi
sed 's/^Error: //' "$OUT/build.log" | grep -E '^[^ ]+\([^ ]*\)[^ ]*( @[0-9]+)?: ' >"$OUT/errors" || { tail -20 "$OUT/build.log"; exit 1; }
echo "FAIL: $(wc -l <"$OUT/errors" | tr -d ' ') build errors, in $OUT/errors. Most common:"
sed -E 's/^[^ ]+( @[0-9]+)?: //' "$OUT/errors" | sort | uniq -c | sort -rn | sed -n 1,25p
exit 1
