#!/bin/bash
# Concurrent builds sharing one /tmp cache: different -o and the same -o.
source "$(dirname "$0")/env.sh"
set -u
IN="$W/in"; C="$W/concurrent"; rm -rf "$C"; mkdir -p "$C"
LOG="$RAW/concurrency.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
src="$IN/classes/checks"
for round in 1 2 3; do
  K="$C/cache$round"
  "$SB" build --cache-dir "$K" -j 4 --main-class Checks "$src" -o "$C/r$round-a" --stats-json "$C/r$round-a.json" >"$C/r$round-a.log" 2>&1 & p1=$!
  "$SB" build --cache-dir "$K" -j 4 --main-class Checks "$src" -o "$C/r$round-b" --stats-json "$C/r$round-b.json" >"$C/r$round-b.log" 2>&1 & p2=$!
  wait $p1; s1=$?; wait $p2; s2=$?
  o1=$("$C/r$round-a" | shasum | cut -c1-12); o2=$("$C/r$round-b" | shasum | cut -c1-12)
  say "round $round different -o: exits $s1/$s2; program output digests $o1/$o2; warnings: $(cat "$C/r$round-a.log" "$C/r$round-b.log" | grep -c -i warn)"
  # same -o, same cache, two at once (cold cache)
  K2="$C/samecache$round"
  "$SB" build --cache-dir "$K2" -j 4 --main-class Checks "$src" -o "$C/same$round" >"$C/same$round-1.log" 2>&1 & p1=$!
  "$SB" build --cache-dir "$K2" -j 4 --main-class Checks "$src" -o "$C/same$round" >"$C/same$round-2.log" 2>&1 & p2=$!
  wait $p1; s1=$?; wait $p2; s2=$?
  say "round $round same -o: exits $s1/$s2; runs: $("$C/same$round" | tail -1); leftovers: $(ls "$C" | grep -c "same$round.tmp")"
  # warm rebuild after the race must be up to date or relink cleanly
  "$SB" build --cache-dir "$K2" -j 4 --main-class Checks "$src" -o "$C/same$round" --stats-json "$C/same$round-warm.json" >/dev/null 2>&1
  say "round $round warm rebuild exit=$?; up_to_date=$(python3 -c "import json;print(json.load(open('$C/same$round-warm.json')).get('up_to_date'))")"
done
cat "$C"/*.log > "$RAW/concurrency-builds.log"
