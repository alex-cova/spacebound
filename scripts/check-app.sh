#!/usr/bin/env bash
# The larger applications, ordinary Spring Boot programs: builds the jar of
# each with Maven, records what it answers on the JVM, builds it natively, and
# compares. fixtures/APP/questions.sh asks. Nothing in them is written for
# Spacebound.
#   clinic  pages (Thymeleaf), forms, two languages, a database (Hibernate, H2)
#   office  sign-in, health and metrics, a cache, aspects, tasks, a REST client
#   post    SQL with migrations, signed tokens, uploads, streams, web sockets
#   feed    WebFlux on Netty, R2DBC, events, a reactive client, web sockets
# Usage: scripts/check-app.sh APP... [-- build flags...]
# Needs Maven and its repository. KEEP_JAR=1 uses the jar of an earlier run,
# and APP_JAR=path the jar there.
# PORT is the port of both runs. DETECT=1 builds with the jar and the flags alone, so that Spacebound has to
# find out by itself that Spring processed the application ahead of time.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
PORT=${PORT:-18090}
apps=()
while [ $# -gt 0 ] && [ "$1" != -- ]; do apps+=("$1"); shift; done
[ $# -eq 0 ] || shift
[ ${#apps[@]} -gt 0 ] || { sed -n 2,14p "$0"; exit 2; }

# ask METHOD PATH [options of curl...]: the status and the body of one answer, without times and tokens.
# Spring leaves out the next execution of a task while the last one is due or running, so that goes too.
ask() {
  local method=$1 path=$2; shift 2
  echo "== $method $path $*" | sed -E 's/eyJ[^ ]*/TOKEN/'
  curl -s -m 10 -X "$method" "$@" -w '\n%{http_code} %{content_type} %{redirect_url}\n' "http://127.0.0.1:$PORT$path" |
    sed -E 's/"timestamp\\?":\\?"[^"]*"/"timestamp":"-"/; s/(on|created) [A-Z][a-z]{2} [A-Z][a-z]{2} .*20[0-9]{2}/\1 -/; s/(issuedAt=|"time":"|expired at )20[^]", ]*/\1-/g; s/"nextExecution":\{"time":"-"\},//g; s/"(total|free)":[0-9]+/"\1":0/g; s/^(Date|Last-Modified|Set-Cookie): .*/\1: -/; s/"requestId":"[^"]*"/"requestId":"-"/; s/\[[0-9a-f]{8}-[0-9]+\]/[-]/; s/(created'\''>)[A-Z][^<]*/\1-/'
}
# answers NAME COMMAND...: start it, ask, and stop it with SIGTERM.
answers() {
  local name=$1 status=0; shift
  SERVER_PORT=$PORT "$@" >"$OUT/$name.log" 2>&1 & local pid=$!
  for _ in $(seq 150); do
    curl -s -o /dev/null -m 1 "http://127.0.0.1:$PORT/" && break
    kill -0 $pid 2>/dev/null || break
    sleep 0.2
  done
  (. "fixtures/$app/questions.sh") >"$OUT/$name.out" 2>&1 || true
  kill -TERM $pid 2>/dev/null || true
  wait $pid || status=$?
  echo "exit $status" >>"$OUT/$name.out"
}
# check APP [build flags...]
check() {
  app=$1; shift
  OUT=$SB_CHECK_TMP/spacebound-$app
  rm -rf "$OUT"; mkdir -p "$OUT/app"
  # APP_JAR names a jar that is built already, such as one of another Spring Boot.
  local jar=${APP_JAR:-fixtures/$app/target/$app.jar}
  [ -n "${APP_JAR:-}" ] || { [ -n "${KEEP_JAR:-}" ] && [ -f "$jar" ]; } || mvn -q -B -f "fixtures/$app/pom.xml" clean package >"$OUT/mvn.log" 2>&1 || { tail -20 "$OUT/mvn.log"; return 1; }
  answers jvm java -Dspring.aot.enabled=true -jar "$jar"
  [ "$(grep -c '^200 ' "$OUT/jvm.out")" -ge 10 ] || { echo "FAIL $app: the JVM run failed"; tail -20 "$OUT/jvm.log"; return 1; }
  local build=(--missing-classes=runtime --reflection=app "$@" "$OUT/app" "$jar")
  # A native program has no options of the JVM, so Spring reads this one from a file.
  echo 'spring.aot.enabled=true' >"$OUT/app/spring.properties"
  [ -z "${DETECT:-}" ] || build=("$@" "$jar")
  if ! "$SPACEBOUND" build -o "$OUT/$app" "${build[@]}" >"$OUT/build.log" 2>&1; then
    echo "FAIL $app does not build"; grep -i error "$OUT/build.log" | sed -n 1,25p | cut -c1-300; return 1
  fi
  answers native "$OUT/$app"
  if ! diff "$OUT/jvm.out" "$OUT/native.out"; then
    echo "FAIL $app"; tail -40 "$OUT/native.log" | cut -c1-600; return 1
  fi
  echo "ok $app: $(grep -c '^== ' "$OUT/jvm.out") answers, $(wc -c <"$OUT/$app" | tr -d ' ') bytes"
}
fail=0
for each in "${apps[@]}"; do check "$each" "$@" || fail=1; done
exit $fail
