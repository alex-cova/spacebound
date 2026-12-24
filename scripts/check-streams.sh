#!/usr/bin/env bash
# Stream gate (dev-only: needs javac, java, and a JDK with jmods).
# Supported operations must match the JVM byte for byte. Every unsupported
# call must fail the build with a diagnostic naming the calling method.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/streams
OUT=$FIX/build
NATIVE_OUT=/tmp/spacebound-streams

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -f "$JAVA_HOME/jmods/java.base.jmod" ] || { echo "JDK has no jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$NATIVE_OUT"

fail=0
build() { # main source-dir; compiles that one source into its own directory
  mkdir -p "$OUT/$1"
  javac --release 21 -d "$OUT/$1" "$2/$1.java"
  "$SPACEBOUND" build -o "$NATIVE_OUT/$1" --main-class "$1" --jdk "$JAVA_HOME" "$OUT/$1" \
    >"$NATIVE_OUT/$1.log" 2>&1
}

for main in StreamOps StreamOrder StreamTypes; do
  if ! build "$main" "$FIX/src"; then
    echo "FAIL $main: spacebound build failed"; cat "$NATIVE_OUT/$main.log"; fail=1; continue
  fi
  set +e
  java -cp "$OUT/$main" "$main" >"$NATIVE_OUT/$main.jvm.out" 2>"$NATIVE_OUT/$main.jvm.err"
  jvm_exit=$?
  "$NATIVE_OUT/$main" >"$NATIVE_OUT/$main.sb.out" 2>"$NATIVE_OUT/$main.sb.err"
  sb_exit=$?
  set -e
  ok=1
  diff "$NATIVE_OUT/$main.jvm.out" "$NATIVE_OUT/$main.sb.out" || { echo "FAIL $main: stdout differs"; ok=0; }
  diff "$NATIVE_OUT/$main.jvm.err" "$NATIVE_OUT/$main.sb.err" || { echo "FAIL $main: stderr differs"; ok=0; }
  [ "$jvm_exit" = "$sb_exit" ] || { echo "FAIL $main: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; ok=0; }
  if [ "$ok" = 1 ]; then echo "ok $main (exit $sb_exit)"; else fail=1; fi
done

reject() { # main; then one fixed string per expected diagnostic
  local main=$1; shift
  if build "$main" "$FIX/reject"; then
    echo "FAIL $main: build succeeded, expected a diagnostic"; fail=1; return
  fi
  local ok=1 want
  for want in "$@"; do
    grep -qF -- "$want" "$NATIVE_OUT/$main.log" || { echo "FAIL $main: no diagnostic for: $want"; ok=0; }
  done
  # Nothing else may be reported, least of all JDK internals.
  if grep -vE "^(Error: )?$main[.:].*(is not supported|implementing .* is not supported)" "$NATIVE_OUT/$main.log" \
    | grep -v "keeping temp files" | grep .; then
    echo "FAIL $main: unexpected output above"; ok=0
  fi
  if [ "$ok" = 1 ]; then echo "ok $main ($# rejected)"; else fail=1; fi
}

methods=()
while read -r method; do methods+=("StreamRejects.$method("); done \
  < <(sed -n 's/^ *static Object \([A-Za-z0-9]*\)() {.*/\1/p' "$FIX/reject/StreamRejects.java")
reject StreamRejects "${methods[@]}"
reject OwnCollector "implementing java.util.stream.Collector is not supported"

if build OwnSpliterator "$FIX/reject"; then
  echo "FAIL OwnSpliterator: build succeeded, expected a diagnostic"; fail=1
elif grep -qF "collection with its own spliterator(): OwnSpliterator" "$NATIVE_OUT/OwnSpliterator.log"; then
  echo "ok OwnSpliterator (rejected)"
else
  echo "FAIL OwnSpliterator: wrong diagnostic"; cat "$NATIVE_OUT/OwnSpliterator.log"; fail=1
fi

exit $fail
