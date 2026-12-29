#!/bin/bash
# After a failed build: is the previous executable intact, is anything partial
# left next to it, is a stats file written, are temp dirs kept and reported?
source "$(dirname "$0")/env.sh"
set -u
IN="$W/in"; P="$W/partial"; rm -rf "$P"; mkdir -p "$P"
LOG="$RAW/partial-outputs.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }

"$SB" build --no-cache -j 4 "$IN/hello.jar" -o "$P/app" >/dev/null 2>&1
say "baseline: $(shasum -a 256 "$P/app" | cut -c1-16) $(stat -f '%i %m' "$P/app")"

# 1. Compile error (unresolved class) to the same -o, with --stats-json
"$SB" build --no-cache -j 4 "$IN/unresolved-only.jar" -o "$P/app" --stats-json "$P/fail1.json" >/dev/null 2>"$P/fail1.err"
say "compile-error exit=$? app: $(shasum -a 256 "$P/app" | cut -c1-16) $(stat -f '%i %m' "$P/app")"
say "  stats written on compile error: $( [ -f "$P/fail1.json" ] && python3 -c "import json,sys;d=json.load(open('$P/fail1.json'));print('linked=',d.get('linked'),'diagnostics=',d.get('diagnostics'))" || echo no)"

# 2. Link failure (simulated linker) to the same -o
"$SB" build --no-cache -j 4 --clang "$CASES/fake-clang-linkfail.sh" "$IN/hello.jar" -o "$P/app" --stats-json "$P/fail2.json" >/dev/null 2>"$P/fail2.err"
say "link-failure exit=$? app: $(shasum -a 256 "$P/app" | cut -c1-16) $(stat -f '%i %m' "$P/app")"
say "  leftovers next to -o: $(ls "$P" | grep -E '\.tmp\.' | tr '\n' ' ')"
say "  stats written on link failure: $( [ -f "$P/fail2.json" ] && echo yes || echo no)"
kept=$(grep -o 'keeping temp files at [^ ]*' "$P/fail2.err" | awk '{print $5}')
say "  temp dir reported: ${kept:-none}; exists: $( [ -n "$kept" ] && [ -d "$kept" ] && echo yes || echo no); files: $( [ -n "$kept" ] && ls "$kept" | wc -l)"

# 3. Stats path unwritable on an otherwise successful build: is -o replaced although exit != 0?
cp "$P/app" "$P/app.before"
"$SB" build --no-cache -j 4 --main-class Main --missing-classes=runtime "$IN/unresolved-only.jar" -o "$P/app" --stats-json /nonexistent-dir/s.json >/dev/null 2>"$P/fail3.err"
st=$?
say "stats-unwritable exit=$st; -o replaced: $(cmp -s "$P/app" "$P/app.before" && echo no || echo yes)"

# 4. -o names the input jar (user mistake)
cp "$IN/hello.jar" "$P/input-copy.jar"
"$SB" build --no-cache -j 4 "$P/input-copy.jar" -o "$P/input-copy.jar" >/dev/null 2>"$P/fail4.err"
say "-o == input jar: exit=$? ; file type now: $(file -b "$P/input-copy.jar" | cut -c1-40)"

# 5. -o names an input class directory's class file
mkdir -p "$P/cls" && cp "$IN/classes/hello/Hello.class" "$P/cls/"
"$SB" build --no-cache -j 4 --main-class Hello "$P/cls" -o "$P/cls/Hello.class" >/dev/null 2>"$P/fail5.err"
say "-o == input .class: exit=$? ; file type now: $(file -b "$P/cls/Hello.class" | cut -c1-40)"

# 6. Interrupted build (SIGINT during codegen/clang): what stays behind?
before=$(ls -d "$TMPDIR"/spacebound-build-* 2>/dev/null | wc -l)
"$SB" build --no-cache -j 4 -O2 "$IN/hello.jar" -o "$P/app-int" >/dev/null 2>&1 &
pid=$!
sleep 0.6; kill -INT $pid; wait $pid; st=$?
after=$(ls -d "$TMPDIR"/spacebound-build-* 2>/dev/null | wc -l)
say "SIGINT exit=$st; new temp dirs left: $((after - before)); leftovers next to -o: $(ls "$P" | grep -E 'app-int' | tr '\n' ' ')"
cp "$P"/fail*.err "$RAW/" 2>/dev/null
