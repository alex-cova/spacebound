#!/usr/bin/env bash
# Java libraries in a Swift app (needs javac, java and swift on PATH).
# `spacebound swift` makes two packages of fixtures/swift/src, and the app in
# fixtures/swift/app calls them. It prints what Check.java prints on the JVM,
# then calls from many threads, also while the collector runs all the time.
# Also checks the header in C and C++, what the command refuses, and the
# example in examples/swift.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/swift
OUT=$FIX/build
NATIVE_OUT=/tmp/spacebound-swift

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT" "$NATIVE_OUT"
javac -parameters -d "$OUT" "$FIX"/src/*.java "$FIX"/src/*/*.java
case $SPACEBOUND in /*) ;; *) SPACEBOUND=$PWD/$SPACEBOUND ;; esac
CLASSES=$PWD/$OUT

fail=0
ok() { echo "ok $1"; }
bad() { echo "FAIL $1"; fail=1; }

library() { # name export...
  local name=$1 exports=() e
  shift
  for e in "$@"; do exports+=(--export "$e"); done
  "$SPACEBOUND" swift --name "$name" -o "$NATIVE_OUT/$name" --jdk "$JAVA_HOME" "${exports[@]}" "$CLASSES" \
    >"$NATIVE_OUT/$name.log" 2>&1
}
if library Demo demo.Numbers demo.Texts other.Texts demo.Bytes demo.Failures demo.Broken demo.Work; then
  ok "library"
else
  bad "library"; tail -5 "$NATIVE_OUT/Demo.log"; exit 1
fi
# What Swift can't have is named, and doesn't stop the build.
cat >"$NATIVE_OUT/skipped" <<'EOF'
spacebound: not exported: demo.Numbers.sum(int[]): Swift can't have int[] yet
spacebound: not exported: demo.Numbers.list(): Swift can't have java.util.List yet
EOF
if cmp -s "$NATIVE_OUT/skipped" "$NATIVE_OUT/Demo.log"; then ok "skipped methods"; else bad "skipped methods"; cat "$NATIVE_OUT/Demo.log"; fi
library Second demo.Numbers.count "demo.Numbers.counted()I" || { bad "second library"; cat "$NATIVE_OUT/Second.log"; }

# Names come from the class files: here of `javac -parameters`, in the example
# of `javac -g`.
if grep -qF 'public static func `init`(_ `in`: String?) throws -> String! {' "$NATIVE_OUT/Demo/Sources/Demo/Demo.swift"; then
  ok "names"
else
  bad "names"
fi

header=$(find "$NATIVE_OUT/Demo" -name CDemo.h)
if clang -x c -std=c11 -Wall -Wextra -Werror -pedantic -fsyntax-only "$header" &&
  clang -x c++ -std=c++17 -Wall -Wextra -Werror -pedantic -fsyntax-only "$header"; then ok "header"; else bad "header"; fi

# A build with nothing to do leaves the files alone, and one that lacks a file
# makes it again.
touch "$NATIVE_OUT/before"
library Demo demo.Numbers demo.Texts other.Texts demo.Bytes demo.Failures demo.Broken demo.Work
if [ -z "$(find "$NATIVE_OUT/Demo" -type f -newer "$NATIVE_OUT/before")" ]; then ok "nothing to do"; else bad "nothing to do"; fi
rm "$NATIVE_OUT/Second/Sources/Second/Second.swift"
library Second demo.Numbers.count "demo.Numbers.counted()I"
if [ -s "$NATIVE_OUT/Second/Sources/Second/Second.swift" ]; then ok "a missing file"; else bad "a missing file"; fi

refuses() { # text name export...
  local text=$1 code=0
  shift
  library "$@" || code=$?
  if [ "$code" = 1 ] && grep -qF "$text" "$NATIVE_OUT/$1.log"; then ok "refuses: $text"; else
    bad "refuses: $text (exit $code)"; tail -3 "$NATIVE_OUT/$1.log"
  fi
}
refuses "demo.Numbers.sum(int[]): Swift can't have int[] yet" Refused demo.Numbers.sum
refuses "demo.Numbers.hidden() is not public and static" Refused demo.Numbers.hidden
refuses "the inputs have no such class or method" Refused demo.Nothing.at
refuses "the inputs have no such class or method" Refused java.lang.Math.abs
mkdir -p "$NATIVE_OUT/Taken"
echo mine >"$NATIVE_OUT/Taken/notes.txt"
refuses "is not a package of" Taken demo.Numbers
[ "$(ls "$NATIVE_OUT/Taken")" = notes.txt ] || bad "touched a directory that is not its own"

java -cp "$OUT" Check >"$NATIVE_OUT/App.jvm.out"
cp -R "$FIX/app" "$NATIVE_OUT/app"
if swift build --package-path "$NATIVE_OUT/app" >"$NATIVE_OUT/app.log" 2>&1; then
  ok "app"
else
  bad "app"; grep -E "error|ld:" "$NATIVE_OUT/app.log" | head -20; exit 1
fi
if grep -E "warning: .*(CDemo|Demo\.swift)" "$NATIVE_OUT/app.log"; then bad "warnings"; else ok "no warnings"; fi
app=$(swift build --package-path "$NATIVE_OUT/app" --show-bin-path)/App

run() { # label env...
  local label=$1 code=0
  shift
  env "$@" "$app" >"$NATIVE_OUT/App.sb.out" 2>"$NATIVE_OUT/App.err" || code=$?
  if [ "$code" != 0 ]; then
    bad "$label: exit $code"; tail -5 "$NATIVE_OUT/App.sb.out" "$NATIVE_OUT/App.err"
  elif ! cmp -s "$NATIVE_OUT/App.jvm.out" "$NATIVE_OUT/App.sb.out"; then
    bad "$label: output differs"; diff -a "$NATIVE_OUT/App.jvm.out" "$NATIVE_OUT/App.sb.out" | head -10 || true
  else
    ok "$label"
  fi
}
run "stress=97" SPACEBOUND_GC_STRESS=97 ROUNDS=10
run "stress=1000" SPACEBOUND_GC_STRESS=1000 ROUNDS=20
run "calls and threads" ROUNDS=200

if SPACEBOUND="$SPACEBOUND" examples/swift/run.sh >"$NATIVE_OUT/example.out" 2>"$NATIVE_OUT/example.err" &&
  cmp -s examples/swift/expected.txt "$NATIVE_OUT/example.out" &&
  grep -qF 'func slug(_ title: String?)' examples/swift/TextTools/Sources/TextTools/TextTools.swift; then
  ok "example"
else
  bad "example"; diff examples/swift/expected.txt "$NATIVE_OUT/example.out" || true; tail -5 "$NATIVE_OUT/example.err"
fi

if [ "$fail" = 0 ]; then echo "SWIFT PASSED"; else echo "SWIFT FAILED"; fi
exit "$fail"
