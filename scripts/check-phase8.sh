#!/usr/bin/env bash
# Phase-8 gate (needs javac and java on PATH; scripts/ci.sh runs it).
# Object cache, parallel Clang jobs (-j), and clean.
# 1. Sequential cold build populates the cache (all misses).
# 2. Same build again: all hits, only the link runs Clang; the cached
#    binary runs with JVM parity (proves cached objects are valid).
# 3. Parallel build into a fresh cache: byte-identical cached objects to
#    the sequential run (proves -j8 == -j1 codegen), binary runs parity-clean.
#    Final binaries are NOT byte-compared: Apple's linker stamps a random
#    LC_UUID and the PID tmp path into the ad-hoc signature every link.
# 4. clean wipes the cache; cleaning twice is fine.
# 5. Without flags: the default cache, a build with nothing to do, an output
#    that something else changed, clean, and --no-cache.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/phase8
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-phase8

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

sb_build
mkdir -p "$OUT" "$NATIVE_OUT"
# Leftover objects in /tmp would count as hits. Both caches start empty.
rm -rf "$NATIVE_OUT/cacheA" "$NATIVE_OUT/cacheB"
javac --release 17 -d "$OUT" "$FIX"/src/*.java

fail=0
# 7 app modules (Main Alpha Beta Gamma Delta Epsilon Zeta) + JDK metadata
# modules for the admitted slice's interfaces + the runtime + the launcher. Interface
# modules are emitted for every loaded interface, so this counts the whole
# closure, not just app classes.
# The runtime is one object for each unit that its manifest lists.
UNITS=$(python3 -c "import json; print(len(json.load(open('runtime/manifest.json'))['units']))")
SUPPORT=$((UNITS + 1)) # and the launcher
OBJECTS=$((27 + SUPPORT))

set +e
java -cp "$OUT" Main >"$NATIVE_OUT/jvm.out" 2>"$NATIVE_OUT/jvm.err"
jvm_exit=$?
set -e

# 1. Cold sequential build: everything misses.
set +e
"$SPACEBOUND" build -j 1 --cache-dir "$NATIVE_OUT/cacheA" -o "$NATIVE_OUT/cold" \
  --main-class Main --stats-json "$NATIVE_OUT/cold.json" "$OUT" >"$NATIVE_OUT/cold.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL cold: exit $code"; cat "$NATIVE_OUT/cold.log"; fail=1; }
python3 - "$NATIVE_OUT/cold.json" "$OBJECTS" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
want = int(sys.argv[2])
assert s["cache"]["hits"] == 0, s["cache"]
assert s["cache"]["misses"] == want, s["cache"]
assert s["clang_invocations"] == want + 1, s["clang_invocations"]  # objects + link
assert s["cache"]["dir"].endswith("cacheA"), s["cache"]
assert s["methods_analyzed"] > 0
assert s["seconds"]["total"] >= s["seconds"]["fingerprint_after"] >= 0
print("ok cold (misses=%d)" % want)
EOF

# 2. Warm rebuild: all hits, only the link runs Clang.
set +e
"$SPACEBOUND" build -j 1 --cache-dir "$NATIVE_OUT/cacheA" -o "$NATIVE_OUT/warm" \
  --main-class Main --stats-json "$NATIVE_OUT/warm.json" "$OUT" >"$NATIVE_OUT/warm.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL warm: exit $code"; cat "$NATIVE_OUT/warm.log"; fail=1; }
python3 - "$NATIVE_OUT/warm.json" "$OBJECTS" "$SUPPORT" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
want = int(sys.argv[2])
assert s["cache"]["hits"] == want, s["cache"]
assert s["cache"]["misses"] == 0, s["cache"]
assert s["clang_invocations"] == 1, s["clang_invocations"]  # link only
assert s["ir_cache_hits"] == want - int(sys.argv[3]) and s["ir_bytes_generated"] == 0, s
print("ok warm (hits=%d, link-only clang)" % want)
EOF
set +e
"$NATIVE_OUT/warm" >"$NATIVE_OUT/warm.sb.out" 2>"$NATIVE_OUT/warm.sb.err"
sb_exit=$?
set -e
cmp -s "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/warm.sb.out" || { echo "FAIL warm: stdout differs"; fail=1; }
cmp -s "$NATIVE_OUT/jvm.err" "$NATIVE_OUT/warm.sb.err" || { echo "FAIL warm: stderr differs"; fail=1; }
[ "$jvm_exit" = "$sb_exit" ] || { echo "FAIL warm: exit $jvm_exit vs $sb_exit"; fail=1; }

# 3. Parallel build into a fresh cache: identical objects, parity binary.
set +e
"$SPACEBOUND" build -j 8 --cache-dir "$NATIVE_OUT/cacheB" -o "$NATIVE_OUT/par" \
  --main-class Main --stats-json "$NATIVE_OUT/par.json" "$OUT" >"$NATIVE_OUT/par.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL par: exit $code"; cat "$NATIVE_OUT/par.log"; fail=1; }
python3 - "$NATIVE_OUT/par.json" "$OBJECTS" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
want = int(sys.argv[2])
assert s["cache"]["misses"] == want, s["cache"]
print("ok par (misses=%d)" % want)
EOF
if ! diff -r "$NATIVE_OUT/cacheA/objects" "$NATIVE_OUT/cacheB/objects" >/dev/null; then
  echo "FAIL par: cached objects differ from sequential run"; fail=1
else
  echo "ok par (identical objects to sequential run)"
fi
set +e
"$NATIVE_OUT/par" >"$NATIVE_OUT/par.sb.out" 2>"$NATIVE_OUT/par.sb.err"
sb_exit=$?
set -e
cmp -s "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/par.sb.out" || { echo "FAIL par: stdout differs"; fail=1; }
[ "$jvm_exit" = "$sb_exit" ] || { echo "FAIL par: exit $jvm_exit vs $sb_exit"; fail=1; }
if [ "$fail" = 0 ]; then echo "ok par (exit $sb_exit)"; fi

# 4. clean.
set +e
"$SPACEBOUND" clean --cache-dir "$NATIVE_OUT/cacheA" >"$NATIVE_OUT/clean.log" 2>&1
code=$?
set -e
if [ "$code" != 0 ] || [ -e "$NATIVE_OUT/cacheA" ]; then
  echo "FAIL clean"; cat "$NATIVE_OUT/clean.log"; fail=1
else
  echo "ok clean"
fi
set +e
"$SPACEBOUND" clean --cache-dir "$NATIVE_OUT/cacheA" >"$NATIVE_OUT/clean2.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL clean-again: exit $code"; fail=1; }
grep -q "nothing to clean" "$NATIVE_OUT/clean2.log" || { echo "FAIL clean-again: wrong message"; fail=1; }
if [ "$fail" = 0 ]; then echo "ok clean-again"; fi

# 5. Without flags a build uses the default cache, which the variable moves.
export SPACEBOUND_CACHE_DIR="$NATIVE_OUT/cacheD"
rm -rf "$SPACEBOUND_CACHE_DIR" "$NATIVE_OUT/plain"
plain() { # name check [build flags...]: build, compare with the JVM, and check the stats
  local name=$1 check=$2 code=0; shift 2
  "$SPACEBOUND" build -o "$NATIVE_OUT/plain" --main-class Main --stats-json "$NATIVE_OUT/$name.json" "$@" "$OUT" \
    >"$NATIVE_OUT/$name.log" 2>&1 || code=$?
  [ "$code" = 0 ] || { echo "FAIL $name: exit $code"; cat "$NATIVE_OUT/$name.log"; fail=1; return; }
  "$NATIVE_OUT/plain" >"$NATIVE_OUT/$name.sb.out" 2>/dev/null || true
  cmp -s "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/$name.sb.out" || { echo "FAIL $name: stdout differs"; fail=1; }
  if python3 - "$NATIVE_OUT/$name.json" "$OBJECTS" "$check" "$SUPPORT" <<'EOF'
import json, sys
s = json.load(open(sys.argv[1]))
want = int(sys.argv[2])
support = int(sys.argv[4])
hits, misses, clang = s["cache"]["hits"], s["cache"]["misses"], s["clang_invocations"]
# Modules that inline methods of other classes (Main and Epsilon), at -O2
# with the Java IR.
inl = 2 if s["cross_class_inlines"] else 0
assert eval(sys.argv[3]), s
EOF
  then echo "ok $name"; else echo "FAIL $name: stats"; fail=1; fi
}
plain plain '(hits, misses, clang) == (0, want, want + 1)'
[ -d "$SPACEBOUND_CACHE_DIR/objects" ] || { echo "FAIL plain: no default cache"; fail=1; }
# Nothing changed: the build stops before it reads a class.
plain up-to-date '(hits, misses, clang) == (want, 0, 0) and s["up_to_date"] and s["methods_analyzed"] == 0 and s["codegen_modules_attempted"] == 0'
# Something else wrote to the output, so it is linked again.
echo "not a program" >"$NATIVE_OUT/plain"
plain overwritten '(hits, misses, clang) == (want, 0, 1) and "up_to_date" not in s'
# A new file in the inputs that no class depends on: checked, but not linked.
touch "$OUT/unused.txt"
plain unrelated '(hits, misses, clang) == (want, 0, 0) and "up_to_date" not in s'
rm "$OUT/unused.txt"
# A changed class generates code again, and what stays the same comes from the
# cache. Compile into a disposable directory, not the repository's Java sources.
mkdir -p "$NATIVE_OUT/changed-src"
sed 's/return a + b;/return a + b + 1;/' "$FIX/src/Alpha.java" >"$NATIVE_OUT/changed-src/Alpha.java"
javac --release 17 -d "$OUT" "$NATIVE_OUT/changed-src/Alpha.java"
java -cp "$OUT" Main >"$NATIVE_OUT/jvm.out"
# Only the edited class generates IR now, and at -O2 (cross-class inlining)
# Main and Epsilon, which inlined Alpha.sum; the other modules are reused.
plain body-edit 'misses == 1 + inl and hits == want - misses and s["ir_cache_hits"] == want - support - misses and sorted(s["changed_modules"]) == (["Alpha", "Epsilon", "Main"] if inl else ["Alpha"]) and 0 < s["ir_bytes_generated"] < 10000 + 15000 * inl'
javac --release 17 -d "$OUT" "$FIX/src/Alpha.java"
java -cp "$OUT" Main >"$NATIVE_OUT/jvm.out"
# With the old class back, no object is compiled. At -O2 the module index
# still generates IR for Main and Epsilon: it keeps one record per module
# source, which the body edit replaced with one that depends on the edited
# body, and the old objects come from the object cache.
plain edit-back '(hits, misses) == (want, 0) and s["ir_cache_hits"] == want - support - inl and sorted(s.get("changed_modules", [])) == (["Epsilon", "Main"] if inl else []) and (s["ir_bytes_generated"] == 0) == (inl == 0)'
"$SPACEBOUND" clean >"$NATIVE_OUT/clean3.log" 2>&1 || { echo "FAIL clean-default"; fail=1; }
[ ! -e "$SPACEBOUND_CACHE_DIR" ] || { echo "FAIL clean-default: still there"; fail=1; }
plain no-cache '(hits, misses, clang) == (0, want, want + 1)' --no-cache
[ ! -e "$SPACEBOUND_CACHE_DIR" ] || { echo "FAIL no-cache: made a cache"; fail=1; }

# Edits after which the cached objects of other classes are stale. Each build
# uses the cache of the ones before it and has to print what the JVM prints.
EDITS=$NATIVE_OUT/edits
rm -rf "$EDITS"
mkdir -p "$EDITS/src"
edit_build() { # label
  local label=$1
  rm -rf "$EDITS/classes"
  javac --release 17 -d "$EDITS/classes" "$EDITS"/src/*.java
  java -cp "$EDITS/classes" Main >"$EDITS/jvm.out"
  "$SPACEBOUND" build --cache-dir "$EDITS/cache" -o "$EDITS/app" --main-class Main "$EDITS/classes" \
    >"$EDITS/build.log" 2>&1 || { echo "FAIL $label: build"; tail -20 "$EDITS/build.log"; fail=1; return; }
  if "$EDITS/app" >"$EDITS/native.out" 2>&1 && cmp -s "$EDITS/jvm.out" "$EDITS/native.out"; then
    echo "ok $label"
  else
    echo "FAIL $label"; diff "$EDITS/jvm.out" "$EDITS/native.out" | head -5; fail=1
  fi
}
# A lambda takes the superinterfaces of its interface by name.
cat >"$EDITS/src/Main.java" <<'JAVA'
public class Main {
    public static void main(String[] args) {
        Object task = Factory.make();
        System.out.println(task instanceof Tagged);
        ((Task) task).go();
    }
}
interface Tagged {}
// Not `Tasks`: the module index also finds class names inside longer ones.
class Factory { static Task make() { return () -> System.out.println("go"); } }
JAVA
echo 'interface Task { void go(); }' >"$EDITS/src/Task.java"
edit_build lambda-interface
echo 'interface Task extends Tagged { void go(); }' >"$EDITS/src/Task.java"
edit_build lambda-new-superinterface

# A class's field layout changes while a caller's body is away and back. The
# caller's record from before the layout change must not come back with it.
EDITS=$NATIVE_OUT/field-layout
rm -rf "$EDITS"
mkdir -p "$EDITS/src"
cat >"$EDITS/src/Main.java" <<'JAVA'
public class Main {
    public static void main(String[] args) {
        System.out.println(B.read(new A()));
    }
}
JAVA
field_layout_step() { # label A.java B.java
  local label=$1 a=$2 b=$3
  printf '%s\n' "$a" >"$EDITS/src/A.java"
  printf '%s\n' "$b" >"$EDITS/src/B.java"
  edit_build "$label"
}
field_layout_step field-layout-original \
  'class A { int a = 1; int b = 2; }' \
  'class B { static int read(A x) { return x.b; } }'
field_layout_step field-layout-body-edit \
  'class A { int a = 1; int b = 2; }' \
  'class B { static int read(A x) { return x.b + 0; } }'
field_layout_step field-layout-changed \
  'class A { long p = 7, q = 8; int a = 1; int b = 2; }' \
  'class B { static int read(A x) { return x.b + 0; } }'
field_layout_step field-layout-undo \
  'class A { long p = 7, q = 8; int a = 1; int b = 2; }' \
  'class B { static int read(A x) { return x.b; } }'

# Edits of one program, each built on the caches of the builds before it:
# the original, the edit, and the original again. One cache measures what was
# reused. The other only gets verifying builds, which make everything afresh
# and fail if a reused object or analysis result differs.
MUT=$NATIVE_OUT/mutations
rm -rf "$MUT"
mkdir -p "$MUT/a"
cat >"$MUT/a/Main.java" <<'JAVA'
public class Main {
    public static void main(String[] args) {
        System.out.println(Util.describe(new Square(3)));
        System.out.println(Util.sum(new int[] {1, 2, 3}));
        System.out.println(new Greeter().greet("x"));
        System.out.println(new Dog().sound());
        System.out.println(new Box().total());
    }
}
JAVA
echo 'interface Shape { int area(); }' >"$MUT/a/Shape.java"
echo 'class Square implements Shape { final int side; Square(int s) { side = s; } public int area() { return side * side; } }' >"$MUT/a/Square.java"
cat >"$MUT/a/Util.java" <<'JAVA'
class Util {
    static String describe(Shape s) { return "area " + s.area(); }
    static int sum(int[] values) { int total = 0; for (int v : values) total += v; return twice(total); }
    static int twice(int v) { return v * 2; }
}
JAVA
echo 'class Greeter { String greet(String name) { return "hello " + name; } }' >"$MUT/a/Greeter.java"
echo 'class Animal { String sound() { return "..."; } }' >"$MUT/a/Animal.java"
echo 'class Dog extends Animal {}' >"$MUT/a/Dog.java"
echo 'class Box { int a = 1; int b = 2; int total() { return a * 10 + b; } }' >"$MUT/a/Box.java"

mutation() { # name: the edited files are on stdin, each after "=== File.java"
  rm -rf "$MUT/$1"
  cp -R "$MUT/a" "$MUT/$1"
  awk -v dir="$MUT/$1" '/^=== / { file = dir "/" $2; printf "" >file; next } { print >file }'
}
mutation body <<'JAVA'
=== Util.java
class Util {
    static String describe(Shape s) { return "area " + s.area(); }
    static int sum(int[] values) { int total = 1; for (int v : values) total += v; return twice(total); }
    static int twice(int v) { return v * 2; }
}
JAVA
mutation constant <<'JAVA'
=== Greeter.java
class Greeter { String greet(String name) { return "howdy " + name; } }
JAVA
mutation lambda <<'JAVA'
=== Greeter.java
class Greeter {
    String greet(String name) {
        java.util.function.Supplier<String> text = () -> "hello " + name;
        return text.get();
    }
}
JAVA
mutation new-method <<'JAVA'
=== Greeter.java
class Greeter {
    String greet(String name) { return "hello " + mark(name); }
    static String mark(String name) { return "<" + name + ">"; }
}
JAVA
mutation removed-method <<'JAVA'
=== Util.java
class Util {
    static String describe(Shape s) { return "area " + s.area(); }
    static int sum(int[] values) { int total = 0; for (int v : values) total += v; return total * 2; }
}
JAVA
mutation jdk-method <<'JAVA'
=== Greeter.java
class Greeter { String greet(String name) { return Integer.toHexString(name.repeat(3).hashCode()); } }
JAVA
mutation new-class <<'JAVA'
=== Circle.java
class Circle implements Shape { public int area() { return 3; } }
=== Greeter.java
class Greeter { String greet(String name) { return Util.describe(new Circle()) + name; } }
JAVA
mutation override <<'JAVA'
=== Dog.java
class Dog extends Animal { @Override String sound() { return "woof"; } }
JAVA
mutation field-layout <<'JAVA'
=== Box.java
class Box { long p = 7, q = 8; int a = 1; int b = 2; int total() { return a * 10 + b + (int) (p + q); } }
JAVA
mutation interface-default <<'JAVA'
=== Shape.java
interface Shape { int area(); default String unit() { return "cm"; } }
=== Util.java
class Util {
    static String describe(Shape s) { return "area " + s.area() + s.unit(); }
    static int sum(int[] values) { int total = 0; for (int v : values) total += v; return twice(total); }
    static int twice(int v) { return v * 2; }
}
JAVA

mutation_build() { # variant sources label [build flags...]
  local variant=$1 sources=$2 label=$3 cache; shift 3
  local dir=$MUT/$variant
  rm -rf "$dir/classes"
  javac --release 17 -d "$dir/classes" "$MUT/$sources"/*.java
  java -cp "$dir/classes" Main >"$dir/jvm.out"
  for cache in cache verified; do
    local flags=(--stats-json "$dir/$label.$cache.json")
    [ "$cache" = cache ] || flags+=(--verify-module-index --verify-reachability)
    if ! "$SPACEBOUND" build --cache-dir "$dir/$cache" -o "$dir/app-$cache" --main-class Main \
      "${flags[@]}" "$@" "$dir/classes" >"$dir/build.log" 2>&1; then
      echo "FAIL $variant $label ($cache): build"; tail -20 "$dir/build.log"; fail=1; return
    fi
    if ! "$dir/app-$cache" >"$dir/native.out" 2>&1 || ! cmp -s "$dir/jvm.out" "$dir/native.out"; then
      echo "FAIL $variant $label ($cache)"; diff "$dir/jvm.out" "$dir/native.out" | head -5; fail=1; return
    fi
  done
  # An edit regenerates the modules that asked about what it changed: a few
  # here. Undoing it finds the objects of before.
  local most=4
  case $label in
    original) most=1000000 ;;
    *-undone) most=0 ;;
    body | constant) most=1 ;;
  esac
  python3 - "$dir/$label.cache.json" "$variant $label" "$most" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
ok = s["modules_regenerated"] <= int(sys.argv[3])
print("%s %-40s modules %4d/%4d  summaries %5d hit %5d missed" % (
    "ok" if ok else "FAIL", sys.argv[2], s["modules_regenerated"],
    s["modules_regenerated"] + s["modules_reused"],
    s["reachability_summary_hits"], s["reachability_summary_misses"]))
if not ok:
    print("  missed:", s["module_miss_reasons"], s["module_miss_facts"])
    sys.exit(1)
EOF
}
mutations() { # variant [build flags...]
  local variant=$1 edit; shift
  mkdir -p "$MUT/$variant"
  mutation_build "$variant" a original "$@"
  for edit in body constant lambda new-method removed-method jdk-method new-class override field-layout \
    interface-default; do
    mutation_build "$variant" "$edit" "$edit" "$@"
    mutation_build "$variant" a "$edit-undone" "$@"
  done
}
mutations plain
mutations reflection-app --reflection=app
mutations optimized -O2

# Summaries are kept by input path, not by what the program has in it, so the
# JDK methods of one program are offered to the next one there. Each build
# compares them with a fresh analysis.
CROSS=$MUT/cross
mkdir -p "$CROSS"
for program in core/src:LangCore streams/src:OwnCollector reflection/src:ReflectCalls enums/src:EnumBasics core/src:LangCore; do
  src=fixtures/${program%:*} main=${program#*:}
  rm -rf "$CROSS/classes"
  javac --release 21 -d "$CROSS/classes" $(find "$src" -name "*.java") 2>/dev/null
  if "$SPACEBOUND" build --cache-dir "$CROSS/cache" -o "$CROSS/app" --main-class "$main" --reflection=app \
    --verify-reachability "$CROSS/classes" >"$CROSS/build.log" 2>&1; then
    echo "ok summaries verify across programs ($main)"
  else
    echo "FAIL summaries across programs ($main)"; tail -c 600 "$CROSS/build.log"; fail=1
  fi
done

exit "$fail"
