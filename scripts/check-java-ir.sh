#!/usr/bin/env bash
# Optimization IR gate (needs a JDK 21: JAVA_HOME, or the java on PATH).
# Each fixture matches the JVM with --java-ir, at -O0 and -O2, and at least
# one of its methods goes through the IR.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
OUT=$SB_CHECK_TMP/spacebound-java-ir
# Without JAVA_HOME, the JDK of the java on PATH (as in the Linux runner).
if [ -z "${JAVA_HOME:-}" ] && command -v java >/dev/null; then
  JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
fi
[ -x "${JAVA_HOME:-}/bin/javac" ] || { echo "set JAVA_HOME to a JDK 21"; exit 2; }
export JAVA_HOME
mkdir -p "$OUT/classes"
sb_build
# Two caches of this run's own, so that the C runtime is compiled once for
# each and not by every build. The builds whose checks read what code
# generation logs use the second one, where each is the first of its program
# and options, so none takes over a module from an earlier build.
CACHE=$OUT/cache LOGCACHE=$OUT/log-cache
rm -rf "$CACHE" "$LOGCACHE"
"$JAVA_HOME/bin/javac" --release 21 -d "$OUT/classes" fixtures/javair/src/*.java

fail=0
for main in LeafOps Shapes Cleanup Summaries Inlines LoopEdges SpinStop; do
  # Shapes ends with an uncaught exception, so both runs have to fail alike.
  code=0
  "$JAVA_HOME/bin/java" -cp "$OUT/classes" "$main" >"$OUT/$main.jvm.out" 2>/dev/null || code=$?
  for level in 0 2; do
    got=0
    if "$SPACEBOUND" build --java-ir --cache-dir "$CACHE" "-O$level" --jdk "$JAVA_HOME" --main-class "$main" \
        --stats-json "$OUT/$main.json" -o "$OUT/$main" "$OUT/classes" >"$OUT/$main.build.log" 2>&1; then
      "$OUT/$main" >"$OUT/$main.sb.out" 2>"$OUT/$main.sb.err" || got=$?
      if [ "$got" = "$code" ] && cmp -s "$OUT/$main.jvm.out" "$OUT/$main.sb.out"; then
        echo "ok $main -O$level"
      else
        echo "FAIL $main -O$level: exit $got, JVM $code"; diff "$OUT/$main.jvm.out" "$OUT/$main.sb.out" | head -10 || true
        fail=1
      fi
    else
      echo "FAIL $main -O$level: build"; tail -20 "$OUT/$main.build.log"; fail=1
    fi
    grep -E '"(methods_(via_java_ir|emitted)|cross_class_inlines|java_ir_fallbacks)"' "$OUT/$main.json" || true
    grep -q '"methods_via_java_ir" *: *[1-9]' "$OUT/$main.json" || { echo "FAIL $main -O$level: no method went through the IR"; fail=1; }
  done
done

# Loop polls (RT-009). LoopEdges again with strips of 3 turns, so that its loops
# cross many strip ends; the log says which loops were strip-mined and which
# polls a call made unneeded. SpinStop has threads spinning in such loops while
# the main thread allocates: under GC stress a missing poll aborts it.
for level in 0 2; do
  if SPACEBOUND_JAVA_IR_LOG=1 SPACEBOUND_STRIP_LENGTH=3 "$SPACEBOUND" build --java-ir --cache-dir "$LOGCACHE" "-O$level" \
      --jdk "$JAVA_HOME" --main-class LoopEdges -o "$OUT/LoopEdges3" "$OUT/classes" >"$OUT/LoopEdges3.log" 2>&1 &&
      "$OUT/LoopEdges3" | cmp -s "$OUT/LoopEdges.jvm.out" - &&
      grep -q 'LoopEdges.twoLoops(II)J: polls: 2 strip-mined' "$OUT/LoopEdges3.log" &&
      grep -q 'LoopEdges.reads(\[II)I: polls: 1 strip-mined' "$OUT/LoopEdges3.log" &&
      ! grep -q 'LoopEdges.sum(\[I)I: polls' "$OUT/LoopEdges3.log"; then
    echo "ok LoopEdges strips of 3 -O$level"
  else
    echo "FAIL LoopEdges strips of 3 -O$level"; grep 'polls:' "$OUT/LoopEdges3.log" | head; fail=1
  fi
  SPACEBOUND_JAVA_IR_LOG=1 "$SPACEBOUND" build --java-ir --cache-dir "$LOGCACHE" "-O$level" --jdk "$JAVA_HOME" \
    --main-class SpinStop -o "$OUT/SpinStop$level" "$OUT/classes" >"$OUT/SpinStop$level.log" 2>&1 || true
  # Polls are dropped only where a call has an entry check, which the
  # inlining pass finds at -O2.
  if [ "$level" = 2 ]; then want='SpinStop.calling()J: polls: 0 strip-mined, 1 dropped'; else want='SpinStop.inner(\[I)J: polls: 1 strip-mined'; fi
  grep -q "$want" "$OUT/SpinStop$level.log" || { echo "FAIL SpinStop -O$level: log lacks: $want"; fail=1; }
  for stress in 97 1000; do
    if SPACEBOUND_GC_STRESS=$stress perl -e 'alarm 300; exec @ARGV' "$OUT/SpinStop$level" 2>&1 |
        cmp -s "$OUT/SpinStop.jvm.out" -; then
      echo "ok SpinStop -O$level stress=$stress"
    else
      echo "FAIL SpinStop -O$level stress=$stress (a hang ends after 300 s)"; fail=1
    fi
  done
done

# -O2 uses the IR without --java-ir, and --no-java-ir turns it off.
for choice in "" --no-java-ir; do
  if "$SPACEBOUND" build $choice --cache-dir "$LOGCACHE" -O2 --jdk "$JAVA_HOME" --main-class LeafOps \
      --stats-json "$OUT/default$choice.json" -o "$OUT/default$choice" "$OUT/classes" >"$OUT/default$choice.log" 2>&1 &&
      "$OUT/default$choice" | cmp -s "$OUT/LeafOps.jvm.out" -; then
    if [ -z "$choice" ]; then want='[1-9]'; else want='0([^0-9]|$)'; fi
    if grep -Eq "\"methods_via_java_ir\" *: *$want" "$OUT/default$choice.json"; then echo "ok -O2 ${choice:-default}"; else
      echo "FAIL -O2 ${choice:-default}: $(grep methods_via_java_ir "$OUT/default$choice.json")"; fail=1; fi
  else
    echo "FAIL -O2 ${choice:-default}: build or output"; tail -20 "$OUT/default$choice.log"; fail=1
  fi
done

# What the summaries say about some methods of Summaries, sizes aside.
SPACEBOUND_JAVA_IR_LOG=1 "$SPACEBOUND" build --java-ir --cache-dir "$LOGCACHE" --jdk "$JAVA_HOME" --main-class Summaries \
  -o "$OUT/Summaries" "$OUT/classes" 2>&1 | grep '^java-ir: summary Summaries\.' |
  grep -v '\.\(main\|<init>\)(' | sed 's/^java-ir: summary Summaries\.//; s/ size=[0-9]*//' >"$OUT/summaries.got" || true
if diff fixtures/javair/summaries.txt "$OUT/summaries.got"; then echo "ok summaries"; else echo "FAIL summaries"; fail=1; fi

# Editing a method that was inlined into another class rebuilds that class.
rm -rf "$OUT/edit" && mkdir -p "$OUT/edit/src" "$OUT/edit/classes"
cat >"$OUT/edit/src/Edit.java" <<'JAVA'
public class Edit {
    public static void main(String[] args) { System.out.println(Edited.value(20)); }
}
JAVA
for factor in 2 3; do
  echo "final class Edited { static int value(int x) { return x * $factor; } }" >"$OUT/edit/src/Edited.java"
  "$JAVA_HOME/bin/javac" --release 21 -d "$OUT/edit/classes" "$OUT"/edit/src/*.java
  got=$("$SPACEBOUND" build --java-ir -O2 --cache-dir "$OUT/edit/cache" --jdk "$JAVA_HOME" --main-class Edit \
    --stats-json "$OUT/edit/stats.json" -o "$OUT/edit/Edit" "$OUT/edit/classes" >"$OUT/edit/build.log" 2>&1 && "$OUT/edit/Edit") || got=failed
  if [ "$got" = $((20 * factor)) ] && grep -q '"cross_class_inlines" *: *[1-9]' "$OUT/edit/stats.json"; then
    echo "ok inlined edit $factor"
  else
    echo "FAIL inlined edit $factor: $got"; fail=1
  fi
done

if [ "$fail" = 0 ]; then echo "JAVA IR PASSED"; else echo "JAVA IR FAILED"; exit 1; fi
