#!/bin/bash
# .sbmeta/.a validation: build a small library, then link an app against an
# intact, a tampered and a missing archive, and a garbled .sbmeta.
source "$(dirname "$0")/env.sh"
set -u
L="$W/libtest"; rm -rf "$L"; mkdir -p "$L/lib" "$L/helper" "$L/app"
LOG="$RAW/lib-integrity.log"; : > "$LOG"
say() { echo "$*" | sed "s#$W#\$W#g" | tee -a "$LOG"; }
cp "$W/in/classes/unresolved/Helper.class" "$L/helper/"
cp "$W/in/classes/unresolved/Main.class" "$L/app/"
(cd "$L/lib" && "$SB" lib --no-cache -j 4 --name helper "$L/helper" >"$L/lib.out" 2>&1); st=$?
say "lib build exit=$st; files: $(ls "$L/lib" | tr '\n' ' ')"
meta=$(ls "$L"/lib/*.sbmeta 2>/dev/null | head -1); [ -z "$meta" ] && meta=$(find "$L" -name '*.sbmeta' | head -1)
say "sbmeta: $meta"
b() { "$SB" build --no-cache -j 4 --no-default-jdk --main-class Main --lib "$meta" "$L/app" -o "$L/app.bin" 2>&1 | grep -v '^spacebound: keeping' | head -3 | tr '\n' ' ' | cut -c1-300; }
say "intact: $(b) exit-run: $("$L/app.bin" go 2>&1 | tr '\n' ' ')"
archive="${meta%.sbmeta}.a"; [ -f "$archive" ] || archive=$(find "$L" -name '*.a' | head -1)
cp "$archive" "$archive.orig"
printf 'X' | dd of="$archive" bs=1 seek=200 conv=notrunc 2>/dev/null
say "archive byte changed: $(b)"
rm "$archive"; say "archive missing: $(b)"
cp "$archive.orig" "$archive"
cp "$meta" "$meta.orig"; printf '{"format":' > "$meta"; say "garbled sbmeta: $(b)"
cp "$meta.orig" "$meta"
python3 - "$meta" <<'EOF'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d['runtimeABI'] = 19; json.dump(d, open(p, 'w'))
EOF
say "older runtime ABI: $(b)"
cp "$meta.orig" "$meta"
"$SB" build --no-cache -j 4 --no-default-jdk --main-class Main --lib "$meta" "$L/app" "$L/helper" -o "$L/app2.bin" > "$L/dup.out" 2>&1
say "class in both input and lib: exit=$? $(head -2 "$L/dup.out" | tr '\n' ' ')"
