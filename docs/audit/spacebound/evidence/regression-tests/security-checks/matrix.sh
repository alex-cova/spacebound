#!/bin/bash
# Exit statuses and messages for common failures, unsupported bytecode and
# unsupported APIs. Also covers DX-004, DX-005, DX-007, DX-008 and DX-010.
NAME=matrix; . "$(dirname "$0")/env.sh"
mkdir -p src cls

cat > src/Hello.java <<'J'
public class Hello { public static void main(String[] args) { System.out.println("hello"); } }
J
cat > src/Gone.java <<'J'
public class Gone { static String hi() { return "hi"; } }
J
cat > src/Uses.java <<'J'
public class Uses {
    public static void main(String[] args) {
        System.out.println("start");
        System.out.println(Gone.hi());
    }
}
J
cat > src/NoMain.java <<'J'
public class NoMain { static int x = 1; }
J
cat > src/A.java <<'J'
public class A { public static void main(String[] args) {} }
J
cat > src/B.java <<'J'
public class B { public static void main(String[] args) {} }
J
cat > src/Native.java <<'J'
public class Native {
    static native void call();
    public static void main(String[] args) { call(); }
}
J
cat > src/Defines.java <<'J'
public class Defines extends ClassLoader {
    public static void main(String[] args) {
        try {
            new Defines().defineClass(null, new byte[] {1}, 0, 1);
        } catch (Throwable t) {
            System.out.println(t.getClass().getName() + ": " + t.getMessage());
        }
    }
}
J
cat > src/Dynamic.java <<'J'
public class Dynamic {
    public static class Target { public static String go() { return "found"; } }
    public static void main(String[] args) throws Exception {
        String name = new StringBuilder("tegraT$cimanyD").reverse().toString();
        System.out.println(Class.forName(name).getMethod("go").invoke(null));
    }
}
J
for p in Hello Uses NoMain A B Native Defines Dynamic; do
  mkdir -p cls/$p && javac --release 21 -d cls/$p -sourcepath src src/$p.java 2>&1 | grep -v '^Note' || true
done
rm cls/Uses/Gone.class
jar --create --file hello.jar --main-class Hello -C cls/Hello .
jar --create --file plain.jar -C cls/Hello .
jar --create --file again.jar --main-class Hello -C cls/Hello .
jar --create --file nomanifest.jar --no-manifest -C cls/Hello .
prev=hello.jar
for i in 1 2 3 4 5 6 7 8 9; do
  rm -rf nest && mkdir -p nest/lib && cp "$prev" "nest/lib/n$i.jar"
  jar --create --file "nest$i.jar" --no-manifest -C nest . && prev="nest$i.jar"
done
printf '#!/bin/sh\ncase " $* " in *--version*|*-dumpmachine*) exec /usr/bin/clang "$@";; *" -c "*) echo "clang: error: simulated compile failure" >&2; exit 1;; esac\nexec /usr/bin/clang "$@"\n' > clang-nocompile
printf '#!/bin/sh\ncase " $* " in *" -c "*|*--version*|*-dumpmachine*) exec /usr/bin/clang "$@";; esac\necho "ld: simulated link failure" >&2; exit 1\n' > clang-nolink
chmod +x clang-nocompile clang-nolink
mkdir -p norelease isdir

B() { run 600 "$SB" build --cache-dir cache "$@"; }
c() { echo; echo "=== $1"; shift; "$@" | cut -c1-600; }
kept() { echo "app is $(shasum -a 256 app | cut -c1-12)"; }

echo "## inputs"
c ok                 B hello.jar -o app
c missing-jar        B does-not-exist.jar -o x
c missing-dir        B does-not-exist -o x
c wrong-extension    B src/Hello.java -o x
echo "## main class"
c main-not-found     B --main-class does.not.Exist hello.jar -o x
c no-manifest        B nomanifest.jar -o x
c no-main-class      B plain.jar -o x
c ambiguous-main     B cls/A cls/B -o x
c class-without-main B --main-class NoMain cls/NoMain -o x
c no-main-anywhere   B cls/NoMain -o x
echo "## duplicate classes (DX-010)"
c two-jars           B hello.jar again.jar -o x
c same-jar-twice     B hello.jar hello.jar -o x
c jar-and-dir        B hello.jar cls/Hello -o x
echo "## nesting (DX-005)"
c nest-8             B --main-class Hello nest8.jar -o nest8.bin
c nest-9             B --main-class Hello nest9.jar -o nest9.bin
echo "## missing classes"
c missing-default    B --main-class Uses cls/Uses -o x
c missing-runtime    B --missing-classes=runtime --main-class Uses cls/Uses -o uses.bin
c missing-run        run 10 ./uses.bin
echo "## malformed and unsupported code"
for case in stack-underflow underflow wild-branch bad-handler bad-constant bad-local fall-off-end \
            truncated-instruction unknown-opcode huge-attribute short-line-table short-bootstrap \
            custom-indy; do
  python3 "$HERE/classgen.py" $case g/$case
  c $case B --main-class Main g/$case -o g/$case.bin
done
echo "short-bootstrap on the JVM: $(limit 60 java -cp g/short-bootstrap Main 2>&1 | grep -m1 -oE 'ClassFormatError.*|ran')"
c custom-indy-run    run 10 g/custom-indy.bin
echo "custom-indy on the JVM: $(limit 60 java -cp g/custom-indy Main 2>&1 | head -1)"
mkdir -p jsr && python3 - "$HERE" <<'P'
import sys
sys.path.insert(0, sys.argv[1])
import classgen
c = classgen.Class("Main")
c.method(*classgen.MAIN, b"\xa8\x00\x04\xb1\x4c\xa9\x01", 1, 2)  # jsr; return; astore_1; ret 1
c.write("jsr")
path = "jsr/Main.class"
data = bytearray(open(path, "rb").read())
data[7] = 49  # class-file 49.0, where jsr is allowed
open(path, "wb").write(data)
P
c jsr                B --main-class Main jsr -o x
echo "## unsupported APIs"
c native-method      B --main-class Native cls/Native -o native.bin
[ -x native.bin ] && c native-run run 10 ./native.bin
c define-class       B --main-class Defines cls/Defines -o defines.bin
[ -x defines.bin ] && c define-class-run run 10 ./defines.bin
c dynamic-name       B --main-class Dynamic cls/Dynamic -o dynamic.bin
[ -x dynamic.bin ] && c dynamic-name-run run 10 ./dynamic.bin
echo "dynamic-name on the JVM: $(limit 60 java -cp cls/Dynamic Dynamic 2>&1 | head -1)"
echo "## toolchain and JDK (DX-007)"
c clang-missing      B --clang /nonexistent/clang hello.jar -o x
c clang-not-clang    B --clang /usr/bin/false hello.jar -o x
c clang-compile-fail run 600 "$SB" build --no-cache --clang "$W/clang-nocompile" hello.jar -o x --stats-json cc.json
echo "stats after a compile failure in clang: $(ls cc.json 2>/dev/null || echo none)"
c jdk-missing        B --jdk /nonexistent/jdk hello.jar -o x
c jdk-no-release     B --jdk "$W/norelease" hello.jar -o x
c pack-bad-name      run 600 "$SB" pack create --cache-dir cache --name 'a/b' cls/Hello
c pack-unknown       B --pack no-such-pack hello.jar -o x
echo "## output paths (DX-004)"
c output-dir-missing B hello.jar -o /nonexistent-dir/app
c output-is-dir      B hello.jar -o isdir
mkdir -p greet && echo 'public class Greeter { public static String greet() { return "hi"; } }' > src/Greeter.java \
  && javac --release 21 -d greet src/Greeter.java
echo "=== swift-link-fail"
echo "$ spacebound swift --name Greet --export Greeter.greet --clang clang-nolink -o pkg greet"
limit 900 "$SB" swift --name Greet --export Greeter.greet --cache-dir cache --clang "$W/clang-nolink" -o pkg greet > swift.txt 2>&1
echo "[exit $?]"; echo "message: $(wc -c < swift.txt | tr -d ' ') bytes"; head -c 300 swift.txt; echo ' ...'
echo "## previous output after a failure"
kept
c link-fail          run 600 "$SB" build --no-cache --clang "$W/clang-nolink" hello.jar -o app --stats-json link.json
kept
python3 -c 'import json;d=json.load(open("link.json"));print("stats after the link failure: linked =",d.get("linked"))'
c compile-fail       run 600 "$SB" build --cache-dir cache --main-class Uses cls/Uses -o app --stats-json compile.json
kept
python3 -c 'import json;d=json.load(open("compile.json"));print("stats after a codegen diagnostic: linked =",d.get("linked"))' 
echo "## usage"
c bare               run 60 "$SB"
c unknown-flag       run 60 "$SB" build --no-such-flag hello.jar
c no-inputs          run 60 "$SB" build -o x
c dev-and-release    run 60 "$SB" build --dev --release hello.jar -o x
c strict-alone       run 60 "$SB" build --reflection-strict hello.jar -o x
c cache-dir-empty    run 60 "$SB" build --cache-dir '' hello.jar -o x
