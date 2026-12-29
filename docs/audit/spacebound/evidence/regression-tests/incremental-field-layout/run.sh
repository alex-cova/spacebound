#!/usr/bin/env bash
# Regression test for JAVA-001 / CACHE-001: an incremental build reuses the
# object of a class whose code reads or writes the fields of another class
# after that other class's field layout changed. The reused object keeps the
# old byte offsets.
#
# Usage: run.sh <spacebound binary> [JAVA_HOME of a JDK 21 with jmods]
# Exit status: 0 when every case matches the JVM, 1 when any case differs.
set -u
SB=${1:?usage: run.sh <spacebound> [JAVA_HOME]}
JAVA_HOME=${2:-${JAVA_HOME:?set JAVA_HOME to a JDK 21}}
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sb-incr-field.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail=0

# Case 1: a field is inserted before the field another class reads.
mkdir -p "$WORK/read/v1" "$WORK/read/v2" "$WORK/read/c1" "$WORK/read/c2" "$WORK/read/app"
cd "$WORK/read"
echo 'public class A { public int a = 1; public int b = 2; }' > v1/A.java
echo 'public class A { public int z = 99; public int a = 1; public int b = 2; }' > v2/A.java
echo 'public class B { public static int read(A x) { return x.b; } }' > B.java
echo 'public class Main { public static void main(String[] a) { System.out.println("b=" + B.read(new A())); } }' > Main.java
javac --release 21 -d c1 v1/A.java B.java Main.java
cp c1/B.class c1/Main.class c2/ && javac --release 21 -d c2 v2/A.java
expected=$(java -cp c2 Main)
cp c1/*.class app/
"$SB" build --no-default-jdk --cache-dir cache --main-class Main -o prog app >/dev/null
cp c2/A.class app/A.class
"$SB" build --no-default-jdk --cache-dir cache --main-class Main -o prog app >/dev/null
actual=$(./prog)
if [ "$actual" = "$expected" ]; then echo "ok   read-after-insert ($actual)"; else echo "FAIL read-after-insert: JVM '$expected' native '$actual'"; fail=1; fi

# Case 2: fields are removed before the reference field another class writes.
# The reused object writes past the end of the smaller object.
mkdir -p "$WORK/write/v1" "$WORK/write/v2" "$WORK/write/c1" "$WORK/write/c2" "$WORK/write/app"
cd "$WORK/write"
echo 'public class A { public long a1, a2, a3, a4; public Object o; }' > v1/A.java
echo 'public class A { public Object o; }' > v2/A.java
cat > B.java <<'EOF'
public class B {
  public static void set(A x, Object v) { x.o = v; }
  public static Object get(A x) { return x.o; }
}
EOF
cat > Main.java <<'EOF'
public class Main {
  public static void main(String[] args) {
    A[] keep = new A[100000];
    for (int i = 0; i < keep.length; i++) { keep[i] = new A(); B.set(keep[i], "v" + i); }
    long sum = 0;
    for (int i = 0; i < keep.length; i++) { Object o = B.get(keep[i]); sum += (o == null ? 0 : o.toString().length()); }
    System.out.println("sum=" + sum + " first=" + B.get(keep[0]) + " direct=" + keep[0].o);
  }
}
EOF
javac --release 21 -d c1 v1/A.java B.java Main.java
cp c1/B.class c1/Main.class c2/ && javac --release 21 -d c2 v2/A.java
expected=$(java -cp c2 Main)
cp c1/*.class app/
"$SB" build --jdk "$JAVA_HOME" --cache-dir cache --main-class Main -o prog app >/dev/null
cp c2/A.class app/A.class
"$SB" build --jdk "$JAVA_HOME" --cache-dir cache --main-class Main -o prog app >/dev/null
actual=$(./prog)
if [ "$actual" = "$expected" ]; then echo "ok   write-after-remove ($actual)"; else echo "FAIL write-after-remove: JVM '$expected' native '$actual'"; fail=1; fi
SPACEBOUND_GC_STRESS=1000 ./prog >/dev/null 2>&1
status=$?
if [ $status -eq 0 ]; then echo "ok   write-after-remove under GC stress"; else echo "FAIL write-after-remove under GC stress: exit $status"; fail=1; fi

# The tool that should have caught it.
"$SB" build --jdk "$JAVA_HOME" --cache-dir cache --main-class Main --verify-module-index -o prog-verify app >/dev/null 2>&1
echo "info --verify-module-index exit $? (non-zero means the index would reuse a stale object)"
exit $fail
