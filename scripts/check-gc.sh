#!/usr/bin/env bash
# Garbage collector gate (dev-only: needs javac and java on PATH).
# The collector core passes its unit test. Each fixture matches the JVM with
# collection off, on, and forced every few allocations, where freed memory is
# poisoned so that a missed reference shows. Garbage does not pile up.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/gc
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-gc
PEAK_LIMIT_MB=260

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

sb_build
mkdir -p "$OUT" "$NATIVE_OUT"
rm -f "${OUT:?}"/*.class
javac -d "$OUT" "$FIX"/src/*.java

fail=0
clang -Wall -Wextra -Wno-unused-function -g -O1 -Iruntime -o "$NATIVE_OUT/gc_test" Tests/RuntimeTests/gc_test.c -lpthread
if "$NATIVE_OUT/gc_test"; then echo "ok core"; else echo "FAIL core"; fail=1; fi
for gc_threads in 1 4; do
  if SPACEBOUND_GC_THREADS=$gc_threads "$NATIVE_OUT/gc_test" >/dev/null; then
    echo "ok core threads=$gc_threads"
  else echo "FAIL core threads=$gc_threads"; fail=1; fi
done

run() { # label main env...
  local label=$1 main=$2 code=0
  shift 2
  env "$@" "$NATIVE_OUT/$main" >"$NATIVE_OUT/$main.sb.out" 2>&1 || code=$?
  if [ "$code" != 0 ]; then
    echo "FAIL $main $label: exit $code"; tail -5 "$NATIVE_OUT/$main.sb.out"; fail=1
  elif ! cmp -s "$NATIVE_OUT/$main.jvm.out" "$NATIVE_OUT/$main.sb.out"; then
    echo "FAIL $main $label: output differs"
    diff "$NATIVE_OUT/$main.jvm.out" "$NATIVE_OUT/$main.sb.out" | head -10 || true
    fail=1
  else
    echo "ok $main $label"
  fi
}

check() { # main stress...; classes come from $CLASSES
  local main=$1 n
  shift
  "$SPACEBOUND" build -o "$NATIVE_OUT/$main" --main-class "$main" \
    --jdk "$JAVA_HOME" "$CLASSES" >"$NATIVE_OUT/$main.build.log" 2>&1 || {
    echo "FAIL $main: spacebound build failed"; tail -5 "$NATIVE_OUT/$main.build.log"; fail=1; return
  }
  java -cp "$CLASSES" "$main" >"$NATIVE_OUT/$main.jvm.out" 2>&1
  run off "$main" SPACEBOUND_GC=0
  run on "$main" SPACEBOUND_GC=1
  for n in "$@"; do run "stress=$n" "$main" SPACEBOUND_GC_STRESS="$n" SPACEBOUND_GC_VERIFY=1; done
}

CLASSES=$OUT
check GcGraph 1000 97
check GcArrays 1000 13
check GcRuntime 1000 97
check GcThreads 1000 97
# New threads get at least 8 MiB of stack and a larger requested size.
check ThreadStacks 1000 97
# Racy publication: final fields, class pointers, runtime strings/arrays/boxes (RT-006).
check Publication 1000
check GcSockets 1000 7
check GcStrings 1000 1
check GcGenerations 1000 97
check GcMoves 20000
check GcTables 1000 20000
run "stress=97 no verify" GcTables SPACEBOUND_GC_STRESS=97
check GcBuilders 1000 97
check StackObjects 1000 97
# StackSlots relies on an explicit System.gc(), which collecting-off mode
# disables, so run it like FinalizerTest with collection enabled/stressed.
"$SPACEBOUND" build -o "$NATIVE_OUT/StackSlots" --main-class StackSlots \
  --jdk "$JAVA_HOME" "$CLASSES" > "$NATIVE_OUT/StackSlots.build.log" 2>&1 || {
  echo "FAIL StackSlots: spacebound build failed"; tail -5 "$NATIVE_OUT/StackSlots.build.log"; fail=1
}
if [ -x "$NATIVE_OUT/StackSlots" ]; then
  java -cp "$CLASSES" StackSlots >"$NATIVE_OUT/StackSlots.jvm.out" 2>&1
  run "StackSlots on" StackSlots SPACEBOUND_GC=1
  run "StackSlots stress=1000" StackSlots SPACEBOUND_GC_STRESS=1000 SPACEBOUND_GC_VERIFY=1
  run "StackSlots stress=97" StackSlots SPACEBOUND_GC_STRESS=97 SPACEBOUND_GC_VERIFY=1
fi
check AllocDrop 20000
check NoGarbage
# finalize() runs once for dead objects with overrides, and an exception from
# one finalizer does not stop the handler. A live array of finalizable objects
# exercises pointer updates while the collector moves them.
"$SPACEBOUND" build -o "$NATIVE_OUT/FinalizerTest" --main-class FinalizerTest \
  --jdk "$JAVA_HOME" "$CLASSES" >"$NATIVE_OUT/FinalizerTest.build.log" 2>&1 || {
  echo "FAIL FinalizerTest: spacebound build failed"; tail -5 "$NATIVE_OUT/FinalizerTest.build.log"; fail=1
}
if [ -x "$NATIVE_OUT/FinalizerTest" ]; then
  java -cp "$CLASSES" FinalizerTest >"$NATIVE_OUT/FinalizerTest.jvm.out" 2>&1
  run "FinalizerTest on" FinalizerTest SPACEBOUND_GC=1
  run "FinalizerTest stress=1000" FinalizerTest SPACEBOUND_GC_STRESS=1000
fi

# Allocation without a call (`--inline-alloc`), which needs -O2. The stress
# and heap limit runs take the runtime's path from the same code.
"$SPACEBOUND" build --inline-alloc -O2 -o "$NATIVE_OUT/InlineAlloc" --main-class InlineAlloc \
  --jdk "$JAVA_HOME" "$CLASSES" >"$NATIVE_OUT/InlineAlloc.build.log" 2>&1 || {
  echo "FAIL InlineAlloc: spacebound build failed"; tail -5 "$NATIVE_OUT/InlineAlloc.build.log"; fail=1
}
if [ -x "$NATIVE_OUT/InlineAlloc" ]; then
  java -cp "$CLASSES" InlineAlloc >"$NATIVE_OUT/InlineAlloc.jvm.out" 2>&1
  run on InlineAlloc SPACEBOUND_GC=1
  # Young collections while the fast path is in use, and then the slow path only.
  run verify InlineAlloc SPACEBOUND_GC_VERIFY=1
  run "stress=1000" InlineAlloc SPACEBOUND_GC_STRESS=1000 SPACEBOUND_GC_VERIFY=1
  java -Xmx32m -cp "$CLASSES" InlineAlloc >"$NATIVE_OUT/InlineAlloc.jvm.out" 2>&1
  run "heap limit" InlineAlloc SPACEBOUND_MAX_HEAP=32M
fi

# Blocking calls while the world stops, with the lock on the way into and out
# of them and without it.
check GcTransitions
if [ -x "$NATIVE_OUT/GcTransitions" ]; then
  run "stress=1000" GcTransitions GC_TRANSITIONS_SMALL=1 SPACEBOUND_GC_STRESS=1000 SPACEBOUND_GC_VERIFY=1
fi
if [ -x "$NATIVE_OUT/GcTransitions" ]; then
  run "fast safe regions" GcTransitions SPACEBOUND_GC_FAST_SAFE=1
  run "fast safe regions, verify" GcTransitions SPACEBOUND_GC_FAST_SAFE=1 SPACEBOUND_GC_VERIFY=1
  run "fast safe regions, stress=1000" GcTransitions GC_TRANSITIONS_SMALL=1 SPACEBOUND_GC_FAST_SAFE=1 SPACEBOUND_GC_STRESS=1000 SPACEBOUND_GC_VERIFY=1
fi

# A heap limit raises a catchable OutOfMemoryError and collection recovers.
"$SPACEBOUND" build -o "$NATIVE_OUT/HeapLimit" --main-class HeapLimit \
  --jdk "$JAVA_HOME" "$CLASSES" >"$NATIVE_OUT/HeapLimit.build.log" 2>&1 || {
  echo "FAIL HeapLimit: spacebound build failed"; tail -5 "$NATIVE_OUT/HeapLimit.build.log"; fail=1
}
if [ -x "$NATIVE_OUT/HeapLimit" ]; then
  java -Xmx16m -cp "$CLASSES" HeapLimit >"$NATIVE_OUT/HeapLimit.jvm.out" 2>&1
  SPACEBOUND_MAX_HEAP=16M "$NATIVE_OUT/HeapLimit" >"$NATIVE_OUT/HeapLimit.sb.out" 2>&1 || {
    echo "FAIL HeapLimit: native exited nonzero"; fail=1
  }
  if cmp -s "$NATIVE_OUT/HeapLimit.jvm.out" "$NATIVE_OUT/HeapLimit.sb.out"; then
    echo "ok HeapLimit"
  else
    echo "FAIL HeapLimit: output differs"
    diff "$NATIVE_OUT/HeapLimit.jvm.out" "$NATIVE_OUT/HeapLimit.sb.out" | head -10 || true
    fail=1
  fi
fi

# Past the limit, an allocation throws OutOfMemoryError before the
# constructor runs, and soft references are cleared before that (GC-005).
check_limited() { # main limit stress...; the JVM runs with -Xmx<limit>
  local main=$1 limit=$2 n
  shift 2
  "$SPACEBOUND" build -o "$NATIVE_OUT/$main" --main-class "$main" \
    --jdk "$JAVA_HOME" "$CLASSES" >"$NATIVE_OUT/$main.build.log" 2>&1 || {
    echo "FAIL $main: spacebound build failed"; tail -5 "$NATIVE_OUT/$main.build.log"; fail=1; return
  }
  java "-Xmx$limit" -cp "$CLASSES" "$main" >"$NATIVE_OUT/$main.jvm.out" 2>&1
  run "max heap $limit" "$main" SPACEBOUND_MAX_HEAP="$limit"
  for n in "$@"; do
    run "max heap $limit stress=$n" "$main" SPACEBOUND_MAX_HEAP="$limit" SPACEBOUND_GC_STRESS="$n" SPACEBOUND_GC_VERIFY=1
  done
}
check_limited OutOfMemory 64m
check_limited SoftCache 64m 1000 97
# Without a heap limit, when the system maps no more: the emergency reserve
# lets the error be thrown and caught. macOS does not enforce ulimit -v.
if [ "$(uname -s)" = Linux ] && [ -x "$NATIVE_OUT/OutOfMemory" ]; then
  code=0
  (ulimit -v 393216; exec "$NATIVE_OUT/OutOfMemory") >"$NATIVE_OUT/OutOfMemory.ulimit.out" 2>&1 || code=$?
  if [ "$code" != 0 ]; then
    echo "FAIL OutOfMemory ulimit -v: exit $code"; tail -5 "$NATIVE_OUT/OutOfMemory.ulimit.out"; fail=1
  elif ! cmp -s "$NATIVE_OUT/OutOfMemory.jvm.out" "$NATIVE_OUT/OutOfMemory.ulimit.out"; then
    echo "FAIL OutOfMemory ulimit -v: output differs"
    diff "$NATIVE_OUT/OutOfMemory.jvm.out" "$NATIVE_OUT/OutOfMemory.ulimit.out" | head -10 || true
    fail=1
  else
    echo "ok OutOfMemory ulimit -v"
  fi
fi

# Objects that never leave their method are not in the heap.
if SPACEBOUND_GC_LOG=1 "$NATIVE_OUT/NoGarbage" 2>&1 | grep "gc 1:"; then
  echo "FAIL NoGarbage: collects"; fail=1
else
  echo "ok no garbage"
fi

# The stream pipeline runs Java callbacks from C, so force collections there.
for main in StreamOps StreamOrder StreamTypes; do
  CLASSES=$OUT/$main
  mkdir -p "$CLASSES"
  javac --release 21 -d "$CLASSES" "fixtures/streams/src/$main.java"
  check "$main" 1000 7 1
done

# AllocDrop makes about 450 MB of garbage and keeps under 65 MB at a time.
if ! peak_rss "$NATIVE_OUT/peak" "$NATIVE_OUT/AllocDrop" >/dev/null 2>"$NATIVE_OUT/peak.err"; then
  echo "FAIL peak memory: AllocDrop or time failed"; tail -5 "$NATIVE_OUT/peak.err"; fail=1
else
  peak=$(( $(cat "$NATIVE_OUT/peak") / 1048576 ))
  if [ "$peak" -le "$PEAK_LIMIT_MB" ]; then
    echo "peak: ${peak} MB" # apart from the ok line, which -O0 and -O2 runs compare
    echo "ok peak memory"
  else
    echo "FAIL peak memory: ${peak} MB, limit ${PEAK_LIMIT_MB} MB"; fail=1
  fi
fi

if [ "$fail" = 0 ]; then echo "GC PASSED"; else echo "GC FAILED"; exit 1; fi
