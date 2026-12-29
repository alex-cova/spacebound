#!/usr/bin/env bash
# Regression test for SEC-001: a cached object that changed after it was
# stored must not reach a linked program. C1 edits a string inside the
# cached Hello object in place (same size); C2 replaces it with random bytes
# of the same size. Both first make the entry writable again, as anyone who
# can write to the cache can.
#
# Usage: run.sh <spacebound> <JAVA_HOME>
# Exit status: 0 when both rebuilds succeed and print what Hello prints.
set -u
SB=${1:?usage: run.sh <spacebound> <JAVA_HOME>}
JAVA_HOME=${2:?usage: run.sh <spacebound> <JAVA_HOME>}
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="$HERE/../../security-diagnostics/cases/src/hello/Hello.java"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sb-cache-integrity.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
mkdir classes && javac --release 21 -d classes "$SRC" && jar --create --file hello.jar --main-class Hello -C classes .
expected=$(java -jar hello.jar)
fail=0
build() { # cache out
  "$SB" build --cache-dir "$1" -j 4 hello.jar -o "$2" --stats-json "$2.json" >"$2.stdout" 2>"$2.stderr"
}
reasons() { python3 -c "import json;d=json.load(open('$1'));print('hits',d['cache']['hits'],'misses',d['cache']['misses'],'miss_reasons',json.dumps(d.get('module_miss_reasons')))"; }
helloobj() { # the object of module Hello in cache $1
  local d; d=$(awk -F'\t' '$1=="mod" && $2=="Hello" {print $5}' "$1"/module-index/v2/*.txt | tail -1)
  echo "$1/objects/${d:0:2}/${d:2}.o"
}
check() { # name out
  local got; got=$("./$2" 2>&1)
  if [ "$got" = "$expected" ]; then echo "ok   $1 ($got); $(reasons "$2.json")"
  else echo "FAIL $1: expected '$expected', got '$got'"; fail=1; fi
  grep -h "warning: removed" "$2.stderr" | sed 's/^/     /'
}

# C1: the same size, a string constant changed in place.
build c1 c1-a || { echo "FAIL first build"; exit 1; }
obj=$(helloobj c1); chmod u+w "$obj"
python3 - "$obj" <<'EOF'
import sys
p = sys.argv[1]
b = bytearray(open(p, 'rb').read())
i = b.find(b'hello ')
assert i >= 0, 'constant not found'
b[i:i+5] = b'HACKD'
open(p, 'r+b').write(b)
EOF
if build c1 c1-b; then check C1-patched-constant c1-b; else echo "FAIL C1: build exit $?"; tail -3 c1-b.stderr; fail=1; fi

# C2: random bytes of the same size; the build after it must work too.
build c2 c2-a
obj=$(helloobj c2); chmod u+w "$obj"; head -c "$(stat -f %z "$obj")" /dev/urandom > rand; cat rand > "$obj"
if build c2 c2-b; then check C2-garbage c2-b; else echo "FAIL C2: build exit $?"; tail -3 c2-b.stderr; fail=1; fi
if build c2 c2-c; then check C2-next-build c2-c; else echo "FAIL C2 next build: exit $?"; fail=1; fi

# Objects that a build fetched are not the cache's files.
links=$(find c1/objects -name '*.o' -links +1 | wc -l | tr -d ' ')
if [ "$links" = 0 ]; then echo "ok   no cache object has a second link"; else echo "FAIL $links cache objects have more than one link"; fail=1; fi
exit $fail
