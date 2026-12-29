#!/bin/bash
# Build each hand-assembled class (see gen_bad_classes.py) with the release
# compiler, record the exit status and message, and for comparison run the
# JVM's verifier on the same class. Optional: BIN=<sanitizer build> to rerun.
source "$(dirname "$0")/env.sh"
set -u
BIN="${BIN:-$SB}"
tag="${TAG:-release}"
D="$W/badclasses"; rm -rf "$D"; mkdir -p "$D"
python3 "$CASES/gen_bad_classes.py" "$D" >/dev/null
LOG="$RAW/bad-classes-$tag.log"; : > "$LOG"
for dir in "$D"/*/; do
  name=$(basename "$dir")
  "$BIN" build --no-cache -j 4 --main-class "$name" "$dir" -o "$D/$name.bin" >"$D/$name.out" 2>"$D/$name.err"
  st=$?
  ran=""
  if [ $st -eq 0 ] && [ -x "$D/$name.bin" ]; then ran=" | native run: exit=$("$D/$name.bin" >"$D/$name.run" 2>&1; echo $?) $(head -c 200 "$D/$name.run" | tr '\n' ' ')"; fi
  jvm=$(java -cp "$dir" "$name" 2>&1 | head -2 | tr '\n' ' ' | cut -c1-160)
  msg=$(grep -v '^spacebound: keeping' "$D/$name.err" | head -c 260 | tr '\n' ' ')
  printf '%s | exit=%s | %s%s\n   JVM: %s\n' "$name" "$st" "$msg" "$ran" "$jvm" | sed "s#$W#\$W#g" | tee -a "$LOG"
done
