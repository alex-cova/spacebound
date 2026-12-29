#!/bin/bash
# Run normal, supported workloads through the Thread Sanitizer and Address
# Sanitizer builds of the compiler (built from /tmp/sb-audit/src, a pristine
# `git archive` of c728d850, with --scratch-path under /tmp/sb-audit/secdiag).
#   swift build -c debug --sanitize=thread  --scratch-path /tmp/sb-audit/secdiag/build-tsan -j 4
#   swift build -c debug --sanitize=address --scratch-path /tmp/sb-audit/secdiag/build-asan -j 4
source "$(dirname "$0")/env.sh"
set -u
which="${1:-tsan}"
BIN=/tmp/sb-audit/secdiag/build-$which/debug/spacebound
IN="$W/in"; S="$W/san-$which"; rm -rf "$S"; mkdir -p "$S"
LOG="$RAW/sanitizer-$which.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
export TSAN_OPTIONS="halt_on_error=0 second_deadlock_stack=1 log_path=$S/tsan"
export ASAN_OPTIONS="halt_on_error=0 detect_leaks=0 log_path=$S/asan"
step() { # step <name> <args...>  (args starting with `env` run as given)
  local name="$1"; shift
  local t0=$(date +%s)
  if [ "$1" = env ]; then "$@" >"$S/$name.out" 2>"$S/$name.err"; else "$BIN" "$@" >"$S/$name.out" 2>"$S/$name.err"; fi
  local st=$?
  say "$which $name: exit=$st ($(( $(date +%s) - t0 )) s)"
}
step cold-checks build --cache-dir "$S/cache" -j 4 --main-class Checks "$IN/classes/checks" -o "$S/checks"
step warm-checks-newout build --cache-dir "$S/cache" -j 4 --main-class Checks "$IN/classes/checks" -o "$S/checks2"
step nocache-O2-hello build --no-cache -j 4 -O2 "$IN/hello.jar" -o "$S/hello"
step nested-jar build --no-cache -j 4 --main-class Hello "$IN/nest8.jar" -o "$S/nest8"
step garbage-jar build --no-cache -j 4 "$IN/garbage-helper.jar" -o "$S/x"
step lazy-jar-runtime build --no-cache -j 8 --missing-classes=runtime "$IN/unresolved-only.jar" -o "$S/unres"
step streamops-pipeline env SPACEBOUND_CLANG_PIPELINE=1 "$BIN" build --cache-dir "$S/cache2" -j 8 --main-class StreamOps "$IN/classes/streamops" -o "$S/streamops"
step concurrency-cold build --cache-dir "$S/cache2" -j 8 --main-class ConcurrencyCore "$IN/classes/concurrency" -o "$S/concurrency"
step concurrency-warm-verify build --cache-dir "$S/cache2" -j 8 --verify-reachability --main-class ConcurrencyCore "$IN/classes/concurrency" -o "$S/concurrency2"
say "$which program checks output matches JVM: $("$S/checks" 2>&1 | diff -q - "$W/rt/jvm.out" >/dev/null && echo yes || echo no)"
n=$(cat "$S"/$which.* 2>/dev/null | grep -c -E 'WARNING: ThreadSanitizer|ERROR: AddressSanitizer')
say "$which reports: $n"
cat "$S"/$which.* 2>/dev/null > "$RAW/sanitizer-$which-reports.txt" || true
