#!/bin/bash
# Build the same program twice with --no-cache into different output paths
# (and once from a copy of the input in another directory) and compare.
source "$(dirname "$0")/env.sh"
set -u
IN="$W/in"; R="$W/repro"; rm -rf "$R"; mkdir -p "$R/a" "$R/b" "$R/elsewhere"
LOG="$RAW/reproducibility.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
cp "$IN/hello.jar" "$R/elsewhere/hello.jar"
for opt in -O0 -O2; do
  "$SB" build --no-cache -j 4 $opt "$IN/hello.jar" -o "$R/a/hello$opt" >/dev/null 2>&1
  "$SB" build --no-cache -j 4 $opt "$IN/hello.jar" -o "$R/b/hello$opt" >/dev/null 2>&1
  "$SB" build --no-cache -j 4 $opt "$R/elsewhere/hello.jar" -o "$R/b/hello-elsewhere$opt" >/dev/null 2>&1
  "$SB" build --no-cache -j 4 $opt --main-class Checks "$IN/classes/checks" -o "$R/a/checks$opt" >/dev/null 2>&1
  "$SB" build --no-cache -j 4 $opt --main-class Checks "$IN/classes/checks" -o "$R/b/checks$opt" >/dev/null 2>&1
  for p in hello checks; do
    a="$R/a/$p$opt"; b="$R/b/$p$opt"
    if cmp -s "$a" "$b"; then same=identical; else same="differ ($(cmp -l "$a" "$b" | wc -l | tr -d ' ') bytes)"; fi
    say "$p $opt: $(shasum -a 256 "$a" | cut -c1-16) vs $(shasum -a 256 "$b" | cut -c1-16): $same"
    say "  LC_UUID a=$(dwarfdump --uuid "$a" | awk '{print $2}') b=$(dwarfdump --uuid "$b" | awk '{print $2}')"
    # Compare with signature and UUID load commands blanked out
    for f in "$a" "$b"; do cp "$f" "$f.strip"; codesign --remove-signature "$f.strip" 2>/dev/null; done
    if cmp -s "$a.strip" "$b.strip"; then s2=identical; else s2="differ ($(cmp -l "$a.strip" "$b.strip" | wc -l | tr -d ' ') bytes)"; fi
    say "  without code signature: $s2"
    for seg in __TEXT __DATA __DATA_CONST; do
      ha=$(otool -s $seg __text "$a" 2>/dev/null | shasum | cut -c1-12)
    done
    size -m "$a" > "$R/$p$opt.size.a"; size -m "$b" > "$R/$p$opt.size.b"
    say "  size -m equal: $(cmp -s "$R/$p$opt.size.a" "$R/$p$opt.size.b" && echo yes || echo no)"
  done
  e="$R/b/hello-elsewhere$opt"
  say "hello $opt built from another input path: $(cmp -s "$R/a/hello$opt" "$e" && echo identical || echo "differs ($(cmp -l "$R/a/hello$opt" "$e" | wc -l | tr -d ' ') bytes)")"
done
# Paths embedded in executables
for f in "$R/a/hello-O0" "$R/b/hello-elsewhere-O0" "$R/a/checks-O2"; do
  say "strings in $(basename "$f"): $(strings -a "$f" | grep -E '/Users/|/private/|/var/folders|/tmp/|spacebound-build|sb-audit' | sort -u | head -8 | tr '\n' ' ')"
done
