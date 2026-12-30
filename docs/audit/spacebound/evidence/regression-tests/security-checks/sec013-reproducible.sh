#!/bin/bash
# SEC-013, SEC-023: is the same input built twice the same bytes?
NAME=sec013; . "$(dirname "$0")/env.sh"
mkdir -p src cls a b
cat > src/Main.java <<'J'
import java.util.*;

public class Main {
    interface Shape { double area(); }
    record Square(double side) implements Shape { public double area() { return side * side; } }
    public static void main(String[] args) throws Exception {
        var shapes = new ArrayList<Shape>(); shapes.add(new Square(2)); shapes.add(() -> 3.0);
        var names = new TreeMap<String, Integer>(Map.of("b", 2, "a", 1));
        System.out.println(shapes.stream().mapToDouble(Shape::area).sum() + " " + names);
        System.out.println(new String(Main.class.getResourceAsStream("/note.txt").readAllBytes()).trim());
    }
}
J
javac --release 21 -d cls src/Main.java && echo "a resource" > cls/note.txt \
  && jar --create --file app.jar --main-class Main -C cls . || exit 1
same() { if cmp -s "$1" "$2"; then echo "identical: $1 $2"; else echo "DIFFER: $1 $2 ($(cmp -l "$1" "$2" 2>/dev/null | wc -l | tr -d ' ') bytes)"; fi; }
build() { limit 900 "$SB" build "$@" || { echo "build failed"; exit 1; }; }

for o in 0 2; do
  build --no-cache -O$o app.jar -o a/app$o
  build --no-cache -O$o app.jar -o b/app$o
  same a/app$o b/app$o
done
echo "## cold cache against warm cache, -O0"
mkdir -p c d
build --cache-dir cache app.jar -o c/app0
build --cache-dir cache app.jar -o d/app0
same c/app0 d/app0
same a/app0 c/app0
echo "## another output name (the ad-hoc signature holds the name)"
build --no-cache app.jar -o b/other
same a/app0 b/other
cp a/app0 x && cp b/other y && codesign --remove-signature x y
echo "with the signatures removed: $(cmp -l x y | wc -l | tr -d ' ') bytes differ (LC_UUID is 16 bytes)"
./a/app0; ./b/app2
echo "## lib twice"
mkdir lib && printf 'public class Util { public static String hi() { return "hi"; } }\n' > src/Util.java \
  && javac --release 21 -d lib src/Util.java || exit 1
(cd a && limit 900 "$SB" lib --no-cache --name l ../lib) && (cd b && limit 900 "$SB" lib --no-cache --name l ../lib)
same a/l.a b/l.a; same a/l.sbmeta b/l.sbmeta
echo "## lib with a cache: the first build fills it, the second reads it (SEC-023)"
mkdir -p e f
(cd e && limit 900 "$SB" lib --cache-dir "$W/libcache" --name l ../lib) && (cd f && limit 900 "$SB" lib --cache-dir "$W/libcache" --name l ../lib)
same e/l.a f/l.a; same e/l.sbmeta f/l.sbmeta
echo "members, cold: $(ar -t e/l.a | grep -v SYMDEF | tr '\n' ' ')"
echo "members, warm: $(ar -t f/l.a | grep -v SYMDEF | tr '\n' ' ')"
mkdir -p m1 m2 && (cd m1 && ar -x ../e/l.a) && (cd m2 && ar -x ../f/l.a)
cmp "m1/$(ar -t e/l.a | grep -v SYMDEF)" "m2/$(ar -t f/l.a | grep -v SYMDEF)" && echo "the member bytes are identical"
