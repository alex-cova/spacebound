#!/bin/bash
# Interrupt a build (SIGTERM, and SIGINT to a job-controlled child) during the
# Clang stage and look at what stays behind. Foundation ignores TMPDIR on
# macOS (see tmpdir check in NOTES.md), so the build's temp dir is found in the
# per-user Darwin temp dir by its unique module name (Checks-*.ll).
source "$(dirname "$0")/env.sh"
set -u
IN="$W/in"; P="$W/interrupt"; rm -rf "$P"; mkdir -p "$P"
LOG="$RAW/interrupt.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
T=$(getconf DARWIN_USER_TEMP_DIR)
mine() { for d in "$T"/spacebound-build-*; do ls "$d"/Checks-*.ll >/dev/null 2>&1 && echo "$d"; done; }
for d in $(mine); do rm -rf "$d"; done   # leftovers of earlier runs of this script
for sig in TERM INT; do
  rm -f "$P"/app*
  set -m
  "$SB" build --no-cache -j 4 -O2 "$IN/classes/checks" --main-class Checks -o "$P/app" >"$P/$sig.out" 2>"$P/$sig.err" &
  pid=$!
  set +m
  for i in $(seq 1 500); do [ -n "$(mine)" ] && break; sleep 0.005; done
  kill -$sig $pid; wait $pid; st=$?
  sleep 0.5
  left=$(mine)
  say "SIG$sig: exit=$st; temp dir left: ${left:-none} ($( [ -n "$left" ] && ls "$left" | wc -l | tr -d ' ') files); next to -o: $(ls "$P" | grep -E '^app' | tr '\n' ' ')"
  for d in $left; do rm -rf "$d"; done
done
