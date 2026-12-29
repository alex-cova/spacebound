#!/bin/bash
# Benign corruption of cache entries in private /tmp caches, then rebuild.
# Each case uses its own cache so the results do not interact.
source "$(dirname "$0")/env.sh"
set -u
IN="$W/in"; C="$W/cachetests"; rm -rf "$C"; mkdir -p "$C"
LOG="$RAW/cache-integrity.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
build() { # build <cache> <out> [extra...]
  local cache="$1" out="$2"; shift 2
  "$SB" build --cache-dir "$cache" -j 4 "$IN/hello.jar" -o "$out" --stats-json "$out.json" "$@" >"$out.stdout" 2>"$out.stderr"
}
hits() { python3 -c "import json;d=json.load(open('$1'));print('hits',d['cache']['hits'],'misses',d['cache']['misses'],'layers',json.dumps(d.get('cache_layers')),'miss_reasons',json.dumps(d.get('module_miss_reasons')))" 2>/dev/null || echo "no stats"; }
helloobj() { # object path of module Hello in cache $1
  local d; d=$(awk -F'\t' '$1=="mod" && $2=="Hello" {print $5}' "$1"/module-index/v2/*.txt | tail -1)
  echo "$1/objects/${d:0:2}/${d:2}.o"
}

# C1: subtle corruption of a cached object (same size, patched constant)
K="$C/c1"; build "$K" "$C/c1-a"; say "C1 first build exit=$? run: $("$C/c1-a")"
obj=$(helloobj "$K"); say "C1 Hello object: ${obj#$K/}"
python3 - "$obj" <<'EOF'
import sys
p = sys.argv[1]
b = bytearray(open(p, 'rb').read())
i = b.find(b'hello ')
assert i >= 0, 'constant not found'
b[i:i+5] = b'HACKD'
open(p, 'r+b').write(b)   # in place, same size and inode
print('patched at', i)
EOF
build "$K" "$C/c1-b"; st=$?
say "C1 rebuild to new -o after patching cached object: exit=$st; $(hits "$C/c1-b.json")"
say "C1 new executable prints: $("$C/c1-b" 2>&1)"

# C2: garbage object of the same size
K="$C/c2"; build "$K" "$C/c2-a"
obj=$(helloobj "$K"); size=$(stat -f %z "$obj")
head -c "$size" /dev/urandom > "$C/rand"; cat "$C/rand" > "$obj"
build "$K" "$C/c2-b"; st=$?
say "C2 garbage object: exit=$st; stderr: $(tail -c 300 "$C/c2-b.stderr" | tr '\n' ' ')"
build "$K" "$C/c2-c"; st=$?
say "C2 second rebuild (does the cache heal?): exit=$st"
build "$K" "$C/c2-d" --no-cache 2>/dev/null; st=$?
"$SB" build --no-cache -j 4 "$IN/hello.jar" -o "$C/c2-d" >/dev/null 2>&1; st=$?
say "C2 with --no-cache: exit=$st"

# C3: empty object (what a machine crash could leave)
K="$C/c3"; build "$K" "$C/c3-a"
obj=$(helloobj "$K"); : > "$obj"
build "$K" "$C/c3-b"; st=$?
say "C3 empty object: exit=$st; run: $("$C/c3-b" 2>&1); $(hits "$C/c3-b.json")"

# C4: module index garbled
K="$C/c4"; build "$K" "$C/c4-a"
idx=$(ls "$K"/module-index/v2/*.txt); printf 'garbage\x00\xff\n' > "$idx"
build "$K" "$C/c4-b"; st=$?
say "C4 garbled module index: exit=$st; $(hits "$C/c4-b.json")"

# C5: reachability summary with a huge string count, and a truncated one
K="$C/c5"; build "$K" "$C/c5-a"
bin=$(find "$K/reachability" -name '*.bin' | head -1)
say "C5 summary file: ${bin#$K/} ($(stat -f %z "$bin") bytes)"
python3 - "$bin" <<'EOF'
import sys, struct
p = sys.argv[1]
b = bytearray(open(p, 'rb').read())
assert b[:4] == b'SBRH'
b[8:12] = struct.pack('<I', 0xFFFFFFFF)   # string count after magic+version
open(p, 'wb').write(b)
EOF
/usr/bin/time -l "$SB" build --cache-dir "$K" -j 4 "$IN/hello.jar" -o "$C/c5-b" --stats-json "$C/c5-b.json" >"$C/c5-b.stdout" 2>"$C/c5-b.stderr"; st=$?
say "C5 huge string count: exit=$st; maxrss: $(grep 'maximum resident' "$C/c5-b.stderr" | awk '{print $1}'); run: $("$C/c5-b" 2>&1)"
python3 -c "import json;d=json.load(open('$C/c5-b.json'));print('C5 summary stats: loaded',d.get('reachability_summary_loaded'),'hits',d.get('reachability_summary_hits'),'misses',d.get('reachability_summary_misses'))" | tee -a "$LOG"
head -c 100 "$bin" > "$bin.t" && mv "$bin.t" "$bin"
build "$K" "$C/c5-c"; st=$?
say "C5 truncated summary: exit=$st; run: $("$C/c5-c" 2>&1)"

# C6: build record garbled; link stamp garbled
K="$C/c6"; build "$K" "$C/c6-a"
for f in "$K"/builds/[0-9a-f]*.json; do printf '{"broken":' > "$f"; done
build "$K" "$C/c6-a"; st=$?
say "C6 garbled build record, same -o: exit=$st; up_to_date=$(python3 -c "import json;print(json.load(open('$C/c6-a.json')).get('up_to_date'))")"
for f in "$K"/links/*.stamp; do printf 'nonsense' > "$f"; done
for f in "$K"/builds/[0-9a-f]*.json; do printf '{"broken":' > "$f"; done
build "$K" "$C/c6-a"; st=$?
say "C6 garbled link stamp: exit=$st; link_skipped=$(python3 -c "import json;print(json.load(open('$C/c6-a.json')).get('link_skipped'))")"

# C7: toolchain probe cache trusted without revalidation
K="$C/c7"; build "$K" "$C/c7-a"
tc=$(ls "$K"/builds/toolchain-*.json)
python3 - "$tc" <<'EOF'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d['clangVersion'] = 'Apple clang version 99.9.9 (poisoned by audit)'
json.dump(d, open(p, 'w'))
EOF
"$SB" build --cache-dir "$K" -j 4 "$IN/hello.jar" -o "$C/c7-b" -v --stats-json "$C/c7-b.json" >"$C/c7-b.stdout" 2>"$C/c7-b.stderr"; st=$?
say "C7 poisoned clangVersion: exit=$st; $(hits "$C/c7-b.json")"
say "C7 objects keyed with new version string (cache misses expected if version is in key): see above; verbose mentions: $(grep -i 'clang version' "$C/c7-b.stdout" | head -1)"

# C8: simulated `xcode-select -s`: the Clang path and its file identity stay
# the same (like the /usr/bin/clang xcrun shim) while the compiler behind it
# changes. Here a wrapper reads which compiler to run from a separate file.
K="$C/c8"; mkdir -p "$C/c8bin"
printf '%s\n' '#!/bin/bash' 'exec "$(cat '"$C"'/c8bin/selected)" "$@"' > "$C/c8bin/clang"; chmod +x "$C/c8bin/clang"
printf '%s\n' '#!/bin/bash' 'if [ "$1" = "--version" ]; then echo "Apple clang version 99.0.0 (simulated newer Xcode)"; exit 0; fi' 'exec /usr/bin/clang "$@"' > "$C/c8bin/newer-clang"; chmod +x "$C/c8bin/newer-clang"
echo /usr/bin/clang > "$C/c8bin/selected"
build "$K" "$C/c8-a" --clang "$C/c8bin/clang"; say "C8 build with old selection: exit=$?; $(hits "$C/c8-a.json")"
echo "$C/c8bin/newer-clang" > "$C/c8bin/selected"
say "C8 after switch, 'spacebound version' reports: $("$SB" version --clang "$C/c8bin/clang" | grep 'clang version')"
build "$K" "$C/c8-b" --clang "$C/c8bin/clang"; say "C8 build after switch (new -o): exit=$?; $(hits "$C/c8-b.json")"
say "C8 cached toolchain entry still says: $(cat "$K"/builds/toolchain-*.json)"

# C9: `cache clean --cache-dir` pointed at a directory that is not a cache
F="$C/not-a-cache"; mkdir -p "$F/builds" "$F/objects" "$F/src"
echo "precious build script" > "$F/builds/release.sh"; echo "precious" > "$F/objects/notes.txt"; echo "code" > "$F/src/main.c"
"$SB" cache clean --cache-dir "$F" --dry-run > "$C/c9-dry.out" 2>&1; say "C9 dry run exit=$?: $(tr '\n' ' ' < "$C/c9-dry.out" | cut -c1-300)"
"$SB" cache clean --cache-dir "$F" > "$C/c9.out" 2>&1; say "C9 clean exit=$?: $(tr '\n' ' ' < "$C/c9.out" | cut -c1-200)"
say "C9 left in the directory: $(cd "$F" && find . -type f | tr '\n' ' ')"
