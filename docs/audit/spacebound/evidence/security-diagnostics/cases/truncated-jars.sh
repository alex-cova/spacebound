#!/bin/bash
# A jar cut short, as by an interrupted download: ten truncation points of
# one ordinary jar (the unresolved/ classes plus a nested jar), each built once.
source "$(dirname "$0")/env.sh"
set -u
T="$W/truncjars"; rm -rf "$T"; mkdir -p "$T/src/lib"
cp -R "$W/in/classes/unresolved/." "$T/src/"
cp "$W/in/hello.jar" "$T/src/lib/inner.jar"
for i in $(seq 1 40); do printf 'resource %d\n' $i > "$T/src/res$i.txt"; done
jar --create --file "$T/full.jar" --main-class Main -C "$T/src" .
size=$(stat -f %z "$T/full.jar")
LOG="$RAW/truncated-jars.log"; : > "$LOG"
echo "full jar: $size bytes" | tee -a "$LOG"
"$SB" build --no-cache -j 4 "$T/full.jar" -o "$T/full.bin" >/dev/null 2>&1; echo "full: exit=$?" | tee -a "$LOG"
for pct in 10 25 40 50 60 75 90 95 99 999; do
  n=$(( size * pct / 1000 )); [ $pct -eq 999 ] && n=$(( size - 1 ))
  [ $pct -le 99 ] && n=$(( size * pct / 100 ))
  head -c $n "$T/full.jar" > "$T/cut$pct.jar"
  "$SB" build --no-cache -j 4 "$T/cut$pct.jar" -o "$T/cut$pct.bin" >"$T/cut$pct.out" 2>&1
  st=$?
  printf 'cut to %6d bytes: exit=%s %s\n' $n $st "$(tail -1 "$T/cut$pct.out" | cut -c1-140)" | tee -a "$LOG"
done
