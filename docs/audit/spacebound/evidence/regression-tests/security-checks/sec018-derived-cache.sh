#!/bin/bash
# SEC-018: one changed character in the layout cache, and one changed byte in a
# reachability summary. Both files still parse.
NAME=sec018; . "$(dirname "$0")/env.sh"

echo "## layout cache"
mkdir -p l/src l/cls && cd l || exit 1
cat > src/Main.java <<'J'
public class Main {
    static class Shape { String kind() { return "shape"; } String color() { return "none"; } }
    static class Circle extends Shape {
        @Override String kind() { return "circle"; }
        @Override String color() { return "red"; }
    }
    public static void main(String[] args) {
        Shape s = args.length > 3 ? new Shape() : new Circle();
        System.out.println("v1 " + s.kind() + " " + s.color());
    }
}
J
javac --release 21 -d cls src/Main.java || exit 1
run 600 "$SB" build --cache-dir cache --main-class Main cls -o app; run 10 ./app
layout=$(ls cache/layout/v1/*.txt | grep -v shapes)
echo "vtable numbers: $(grep -E $'^(color|kind)\t\\(\\)Ljava/lang/String;\t' "$layout" | tr '\t\n' ' ;')"
sed -i '' $'s/^\\(kind\t()Ljava\\/lang\\/String;\t\\)16$/\\115/' "$layout"
echo "changed to:     $(grep -E $'^(color|kind)\t\\(\\)Ljava/lang/String;\t' "$layout" | tr '\t\n' ' ;')"
sed -i '' 's/"v1 "/"v2 "/' src/Main.java && javac --release 21 -d cls src/Main.java || exit 1
run 600 "$SB" build --cache-dir cache --main-class Main cls -o app2; run 10 ./app2
echo "JVM: $(limit 60 java -cp cls Main)"
cd ..

echo; echo "## reachability summary"
mkdir -p r/src r/cls && cd r || exit 1
cat > src/Main.java <<'J'
public class Main {
    public static void main(String[] args) {
        System.out.println("v1 " + Helper.run(args.length > 3 ? new Shape() : new Circle()));
    }
}
J
echo 'public class Helper { static String run(Shape s) { return s.kindname(); } }' > src/Helper.java
echo 'public class Shape { String kindname() { return "shape"; } }' > src/Shape.java
echo 'public class Circle extends Shape { @Override String kindname() { return "circle"; } }' > src/Circle.java
javac --release 21 -d cls src/*.java || exit 1
run 600 "$SB" build --cache-dir cache --main-class Main cls -o app; run 10 ./app
python3 - <<'P'
import glob
for path in glob.glob("cache/reachability/summaries/*.bin"):
    data = bytearray(open(path, "rb").read())
    at = data.rindex(b"kindname")  # the copy inside a method's recorded actions
    data[at + 7] = ord("f")
    open(path, "wb").write(data)
    print("changed byte %d of %d: kindname -> kindnamf" % (at + 7, len(data)))
P
sed -i '' 's/"v1 "/"v2 "/' src/Main.java && javac --release 21 -d cls src/*.java || exit 1
run 600 "$SB" build --cache-dir cache --main-class Main cls -o app2; run 10 ./app2
echo "## the same cache with --verify-reachability"
sed -i '' 's/"v2 "/"v3 "/' src/Main.java && javac --release 21 -d cls src/*.java || exit 1
echo "$ spacebound build --verify-reachability --cache-dir cache --main-class Main cls -o app3"
limit 600 "$SB" build --verify-reachability --cache-dir cache --main-class Main cls -o app3 2>&1 | cut -c1-200 | head -3
echo "[exit ${PIPESTATUS[0]}]"
