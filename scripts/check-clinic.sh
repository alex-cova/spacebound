#!/usr/bin/env bash
# The larger application of fixtures/clinic, an ordinary Spring Boot program
# with pages (Thymeleaf), forms, two languages and a database (Hibernate and
# H2): build its jar with Maven, record what it answers on the JVM, build it
# natively, and compare.
# Usage: scripts/check-clinic.sh [build flags...]
# Needs Maven and its repository. KEEP_JAR=1 uses the jar of an earlier run.
# PORT is the port of both runs.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
PORT=${PORT:-18090}
OUT=${OUT:-/tmp/spacebound-clinic}
rm -rf "$OUT"; mkdir -p "$OUT/app"
JAR=fixtures/clinic/target/clinic.jar
[ -n "${KEEP_JAR:-}" ] && [ -f "$JAR" ] || mvn -q -B -f fixtures/clinic/pom.xml clean package >"$OUT/mvn.log" 2>&1 || { tail -20 "$OUT/mvn.log"; exit 1; }
echo "jar: $(wc -c <"$JAR" | tr -d ' ') bytes"

# ask METHOD PATH [options of curl...]: the status and the body of one answer, without the time.
ask() {
  local method=$1 path=$2; shift 2
  echo "== $method $path $*"
  curl -s -m 10 -X "$method" "$@" -w '\n%{http_code} %{content_type} %{redirect_url}\n' "http://127.0.0.1:$PORT$path" |
    sed -E 's/"timestamp":"[^"]*"/"timestamp":"-"/; s/(on|created) [A-Z][a-z]{2} [A-Z][a-z]{2} .*20[0-9]{2}/\1 -/'
}
questions() {
  local german='Accept-Language: de'
  ask GET /; ask GET / -H "$german"
  ask GET /owners; ask GET '/owners?page=2'; ask GET '/owners?lastName=Dav'
  ask GET /owners/1; ask GET /owners/4; ask GET /owners/99
  ask GET /owners/new
  ask POST /owners/new -d 'firstName=Ann&lastName=&city=Rome&telephone=12'
  ask POST /owners/new -H "$german" --data-urlencode 'firstName=Åsa' -d 'lastName=Berg&city=Oslo&telephone=x'
  ask POST /owners/new --data-urlencode 'firstName=Åsa' -d 'lastName=Berg&city=Oslo&telephone=123456'
  ask GET /owners/6
  ask POST /owners/1/pets/1/visits -d 'date=2024-02-29&description=check+up'
  ask GET /owners/1
  ask POST /owners/1/pets/9/visits -d 'date=2024-02-29&description=x'
  ask POST /owners/1/pets/1/visits -d 'date=2024-02-31&description=x'
  ask GET /api/owners/3; ask GET '/api/cities?type=dog'; ask GET /nothing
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
  questions >"$OUT/$name.out" 2>&1 || true
  kill -TERM $pid 2>/dev/null || true
  wait $pid || status=$?
  echo "exit $status" >>"$OUT/$name.out"
}
answers jvm java -Dspring.aot.enabled=true -jar "$JAR"
[ "$(grep -c '^200 ' "$OUT/jvm.out")" -ge 10 ] || { echo "the JVM run failed"; tail -20 "$OUT/jvm.log"; exit 1; }
echo "ok on the JVM"

# A native program has no options of the JVM, so Spring reads this one from a file.
echo 'spring.aot.enabled=true' >"$OUT/app/spring.properties"
if ! "$SPACEBOUND" build -o "$OUT/clinic" --missing-classes=runtime --reflection=app "$@" \
  "$OUT/app" "$JAR" >"$OUT/build.log" 2>&1; then
  echo "FAIL: the clinic does not build"; grep -i error "$OUT/build.log" | sed -n 1,25p | cut -c1-300; exit 1
fi
answers native "$OUT/clinic"
if diff "$OUT/jvm.out" "$OUT/native.out"; then echo "ok natively"; else
  echo "FAIL natively"; tail -40 "$OUT/native.log" | cut -c1-600; exit 1
fi
