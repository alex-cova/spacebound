#!/usr/bin/env bash
# JVM fundamentals gate (needs javac and java 21 on PATH, plus that JDK's jmods).
# Numbers, arrays, control flow, instructions that javac never emits, and random
# methods must match the JVM. Classes that break a rule of the JVM's verifier
# must not build.
# Longer runs: RANDOM_SEEDS="$(seq 100 140)" scripts/check-jvm.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/jvm
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-jvm
RANDOM_SEEDS=${RANDOM_SEEDS:-1 2 3}
# The generators use the copy of ASM in JDK 21.
ASM=java.base/jdk.internal.org.objectweb.asm=ALL-UNNAMED

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

sb_build
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT/src" "$OUT/gen" "$OUT/code" "$OUT/bad" "$NATIVE_OUT"
find "$FIX/src" -name "*.java" -print0 | sort -z | xargs -0 javac --release 21 -d "$OUT/src"
javac -nowarn --add-exports "$ASM" -d "$OUT/gen" "$FIX"/gen/*.java 2>/dev/null
generate() { java --add-exports "$ASM" -cp "$OUT/gen" "$@"; }

fail=0
check() { # main-class classes
  local main=$1 classes=$2 want=0 got=0 part bad=0 base="$NATIVE_OUT/$1"
  java -cp "$classes" "$main" >"$base.want.out" 2>"$base.want.err" || want=$?
  "$SPACEBOUND" build -o "$base" --main-class "$main" --jdk "$JAVA_HOME" "$classes" >"$base.build.log" 2>&1 || {
    echo "FAIL $main: spacebound build failed"; tail -20 "$base.build.log"; fail=1; return
  }
  "$base" >"$base.got.out" 2>"$base.got.err" || got=$?
  for part in out err; do
    cmp -s "$base.want.$part" "$base.got.$part" || {
      echo "FAIL $main: std$part differs"; diff "$base.want.$part" "$base.got.$part" | head -20; bad=1; }
  done
  [ "$want" = "$got" ] || { echo "FAIL $main: exit $want (JVM) vs $got (spacebound)"; bad=1; }
  if [ "$bad" = 0 ]; then echo "ok $main"; else fail=1; fi
}

for main in Numbers Arrays1 ArraysDeepRecursion StringGetChars VarHandleDiscardedResult ForNameInit ForNamePrimitiveName NpeText WeakRefToFinalizable Flow ArrayClasses Thrown Traces TraceLines Concats TypeChecks Dispatch DirectCalls Identity Startup SwitchLabels LambdaBridges one.Leaf; do check "$main" "$OUT/src"; done

generate RawCode "$OUT/code"
check Raw "$OUT/code"
generate OldCode "$OUT/src"
for main in Old1 Old4; do check "$main" "$OUT/src"; done
generate DynamicCode "$OUT/src"
check Dynamic "$OUT/src"
for seed in $RANDOM_SEEDS; do
  mkdir -p "$OUT/random$seed"
  generate RandomCode "$OUT/random$seed" "$seed" 4 25
  check "Random$seed" "$OUT/random$seed"
done

check HiddenMethods "$OUT/src"
check one.two_Leaf "$OUT/src"

mkdir -p "$OUT/edges"
generate EdgeCode "$OUT/edges"
check Edges "$OUT/edges"

# Positions in long texts, which take the square of the length if counted from the start.
check LongTexts "$OUT/src"
check Checksums "$OUT/src"

# The messages of null pointers, with and without the names of local variables.
check NullCauses "$OUT/src"
mkdir -p "$OUT/named"
javac -g -d "$OUT/named" "$FIX/src/NullCauses.java"
check NullCauses "$OUT/named"

# A program built with --coverage prints the same, and tells which methods ran.
"$SPACEBOUND" build --coverage -o "$NATIVE_OUT/Covered" --main-class Numbers --jdk "$JAVA_HOME" "$OUT/src" >"$NATIVE_OUT/Covered.log" 2>&1 || {
  echo "FAIL coverage: spacebound build failed"; tail -20 "$NATIVE_OUT/Covered.log"; fail=1; }
SPACEBOUND_COVERAGE=$NATIVE_OUT/Covered.methods "$NATIVE_OUT/Covered" 2>/dev/null | cmp -s - "$NATIVE_OUT/Numbers.want.out" &&
  grep -qxF 'compiled Numbers main ([Ljava/lang/String;)V' "$NATIVE_OUT/Covered.methods" &&
  grep -q '^runtime java/' "$NATIVE_OUT/Covered.methods" && ! sort "$NATIVE_OUT/Covered.methods" | uniq -d | grep -q '^compiled Numbers ' &&
  echo "ok coverage" || { echo "FAIL coverage"; fail=1; }

# These four build, because the build trusts its input there: it does not track
# whether an object is initialized, and does not know the superclasses of
# classes that the runtime implements. See docs/java-base-roadmap.md.
trusted=" InitTwice Uninitialized ThrowsString WrongReceiver "
generate BadCode "$OUT/bad"
for directory in "$OUT"/bad/*; do
  name=$(basename "$directory")
  if java -cp "$directory" "$name" >"$NATIVE_OUT/$name.want.out" 2>&1; then
    echo "FAIL $name: the JVM runs it"; fail=1; continue
  fi
  case "$trusted" in *" $name "*) continue ;; esac
  if "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$name" --jdk "$JAVA_HOME" "$directory" \
    >"$NATIVE_OUT/$name.log" 2>&1; then
    echo "FAIL $name: builds, but the JVM rejects it"; fail=1
  elif ! grep -qE "^(Error: )?$name\.main\(.*@[0-9]+: " "$NATIVE_OUT/$name.log"; then
    echo "FAIL $name: the message does not name the instruction"; head -3 "$NATIVE_OUT/$name.log"; fail=1
  else
    echo "ok $name (rejected)"
  fi
done

if [ "$fail" = 0 ]; then echo "JVM PASSED"; else echo "JVM FAILED"; exit 1; fi
