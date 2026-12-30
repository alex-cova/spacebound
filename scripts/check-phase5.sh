#!/usr/bin/env bash
# Phase-5 gate (needs javac and java on PATH).
# Rebuilds fixtures/phase5, records the JVM baseline, builds with spacebound,
# and diffs stdout, stderr, and exit status byte for byte. Also checks that
# out-of-subset fixtures fail with a precise diagnostic.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/phase5
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-phase5

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
# Whole-input builds reject class files from other JDKs (Beta accepts majors
# 61/65 only), so start from a clean output tree instead of reusing stale
# artifacts that would poison every build on this shared classpath.
rm -rf "$OUT"
mkdir -p "$OUT" "$NATIVE_OUT"
javac --release 17 -d "$OUT" "$FIX"/src/*.java

fail=0
check() { # name main-class [classpath]
  local name=$1 main=$2 cp=${3:-$OUT}
  set +e
  java -cp "$cp" "$main" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
  local jvm_exit=$?
  set -e
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" --no-default-jdk "$cp" >"$NATIVE_OUT/$name.build.log" 2>&1 || {
    echo "FAIL $name: spacebound build failed (exit $?)"; cat "$NATIVE_OUT/$name.build.log"; fail=1; return
  }
  set +e
  "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
  local sb_exit=$?
  set -e
  cmp -s "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" || { echo "FAIL $name: stdout differs"; fail=1; }
  cmp -s "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err" || { echo "FAIL $name: stderr differs"; fail=1; }
  if [ "$jvm_exit" != "$sb_exit" ]; then echo "FAIL $name: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1; fi
  if [ "$fail" = 0 ]; then echo "ok $name (exit $sb_exit)"; fi
}

check main Main
check floatnope FloatNope
check floatops FloatOps
check pop2 Pop2
check arrayclone ArrayClone
check sbhooks SbHooks
check errhooks ErrHooks
check simplename SimpleName
check ifacecast IfaceCast
check lambdahooks LambdaHooks
check identityhashhooks IdentityHashHooks
check systempropertyhooks SystemPropertyHooks
check threadhooks ThreadHooks
check asserthook AssertHook
check mathhooks MathHooks
check defaultmethod DefaultMethod

# StringBuilder.repeat is a Java 21 method. Keep it out of the release-17 tree.
mkdir -p "$OUT/seq"
javac --release 21 -d "$OUT/seq" "$FIX/seq/SeqHooks.java"
check seqhooks SeqHooks "$OUT/seq"

# String(byte[], byte) is in java.lang. javac and java need --patch-module.
# Spacebound reads the class directory directly.
mkdir -p "$OUT/latin1"
# --release rejects --patch-module/--add-exports. Compile these internal-API
# fixtures with -source/-target so they stay inside the accepted class-file
# range; they compile on JDK 21 and later.
javac -source 17 -target 17 --patch-module java.base="$FIX/latin1" -d "$OUT/latin1" "$FIX"/latin1/java/lang/Latin1New.java
set +e
java --patch-module java.base="$OUT/latin1" java.lang.Latin1New >"$NATIVE_OUT/latin1.jvm.out" 2>"$NATIVE_OUT/latin1.jvm.err"
jvm_exit=$?
set -e
"$SPACEBOUND" build -o "$NATIVE_OUT/latin1" --main-class java.lang.Latin1New --no-default-jdk "$OUT/latin1" >"$NATIVE_OUT/latin1.build.log" 2>&1 || {
  echo "FAIL latin1: spacebound build failed"; cat "$NATIVE_OUT/latin1.build.log"; fail=1
}
if [ "$fail" = 0 ]; then
  set +e
  "$NATIVE_OUT/latin1" >"$NATIVE_OUT/latin1.sb.out" 2>"$NATIVE_OUT/latin1.sb.err"
  sb_exit=$?
  set -e
  cmp -s "$NATIVE_OUT/latin1.jvm.out" "$NATIVE_OUT/latin1.sb.out" || { echo "FAIL latin1: stdout differs"; fail=1; }
  cmp -s "$NATIVE_OUT/latin1.jvm.err" "$NATIVE_OUT/latin1.sb.err" || { echo "FAIL latin1: stderr differs"; fail=1; }
  if [ "$jvm_exit" != "$sb_exit" ]; then echo "FAIL latin1: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1; fi
  if [ "$fail" = 0 ]; then echo "ok latin1 (exit $sb_exit)"; fi
fi

# A non-Latin-1 char[] appends UTF-16 units as the JVM does.
mkdir -p "$OUT/wide"
javac --release 17 -d "$OUT/wide" "$FIX"/wide/SbWide.java
check sbwide SbWide "$OUT/wide"

# These patch java.base or use JavaLangAccess, so they run without java. The
# expected text of latin1wide is the JVM's (little-endian UTF-16).
mkdir -p "$OUT/latin1wide" "$OUT/access" "$OUT/caller"
javac -source 17 -target 17 --add-exports java.base/jdk.internal.reflect=ALL-UNNAMED -d "$OUT/caller" "$FIX"/caller/CallerHook.java
javac -source 17 -target 17 --patch-module java.base="$FIX/latin1" -d "$OUT/latin1wide" "$FIX"/latin1/java/lang/Latin1Wide.java
# --release rejects --add-exports of java.base. The class file is still
# the simple invokeinterface this hook lowers.
# JDK 21 does not declare the methods AccessHook exercises on
# JavaLangAccess. Compile against the small interface shim, which javac uses
# instead of the JDK's own declaration; only AccessHook.class is emitted.
javac -source 17 -target 17 --add-exports java.base/jdk.internal.access=ALL-UNNAMED \
  --patch-module java.base="$FIX/access-stub" -d "$OUT/access" "$FIX"/access/AccessHook.java
spacebound_only() {
  local name=$1 main=$2 cp=$3 expected=$4
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" --no-default-jdk "$cp" >"$NATIVE_OUT/$name.build.log" 2>&1 || {
    echo "FAIL $name: spacebound build failed"; cat "$NATIVE_OUT/$name.build.log"; fail=1; return
  }
  set +e
  "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
  local sb_exit=$?
  set -e
  if [ "$sb_exit" != 0 ]; then echo "FAIL $name: exit $sb_exit"; cat "$NATIVE_OUT/$name.sb.err"; fail=1; return; fi
  printf '%s\n' "$expected" >"$NATIVE_OUT/$name.exp"
  cmp -s "$NATIVE_OUT/$name.exp" "$NATIVE_OUT/$name.sb.out" || {
    echo "FAIL $name: stdout differs"; diff -u "$NATIVE_OUT/$name.exp" "$NATIVE_OUT/$name.sb.out" || true; fail=1; return
  }
  if [ -s "$NATIVE_OUT/$name.sb.err" ]; then echo "FAIL $name: stderr not empty"; cat "$NATIVE_OUT/$name.sb.err"; fail=1; return; fi
  echo "ok $name (spacebound only)"
}
spacebound_only latin1wide java.lang.Latin1Wide "$OUT/latin1wide" "2 16640 65"
spacebound_only accesshook AccessHook "$OUT/access" $'2\n65\n233\nUTF-16 String value is not representable\nUTF-16 String value is not representable\n<a-b>\n<>'
spacebound_only callerhook CallerHook "$OUT/caller" "CallerHook"

# multianewarray is lowered in codegen.
mkdir -p "$OUT/multi"
cat > "$NATIVE_OUT/Multi2D.java" <<'EOF'
public class Multi2D {
    public static void main(String[] args) {
        int[][] m = new int[2][3];
        m[1][2] = 7;
        System.out.println(m.length);
        System.out.println(m[1].length + m[1][2]);
    }
}
EOF
javac --release 17 -d "$OUT/multi" "$NATIVE_OUT/Multi2D.java"
check multi2d Multi2D "$OUT/multi"

exit "$fail"
