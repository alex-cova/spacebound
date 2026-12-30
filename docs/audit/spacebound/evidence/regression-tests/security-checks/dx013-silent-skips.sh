#!/bin/bash
# DX-013: damaged files in an input that a build reads without saying so.
NAME=dx013; . "$(dirname "$0")/env.sh"
b() { run 600 "$SB" build --cache-dir cache "$@"; }

echo "## a damaged META-INF/services file (Greeter); Farewell's is intact"
mkdir -p s/src s/cls/META-INF/services && cd s || exit 1
cat > src/Main.java <<'J'
import java.util.ServiceLoader;

public class Main {
    public interface Greeter { String word(); }
    public interface Farewell { String word(); }
    public static class Hi implements Greeter { public String word() { return "hi"; } }
    public static class Bye implements Farewell { public String word() { return "bye"; } }
    public static void main(String[] args) {
        int greeters = 0, farewells = 0;
        for (Greeter g : ServiceLoader.load(Greeter.class)) greeters++;
        for (Farewell f : ServiceLoader.load(Farewell.class)) farewells++;
        System.out.println("greeters " + greeters + ", farewells " + farewells);
    }
}
J
javac --release 21 -d cls src/Main.java || exit 1
printf 'Main$Hi\n' > 'cls/META-INF/services/Main$Greeter'
printf 'Main$Bye\n' > 'cls/META-INF/services/Main$Farewell'
printf 'Manifest-Version: 1.0\nMain-Class: Main\n\n' > cls/META-INF/MANIFEST.MF
python3 "$HERE/zipgen.py" good.jar cls && python3 "$HERE/zipgen.py" bad.jar cls 'META-INF/services/Main$Greeter' || exit 1
for jar in good bad; do
  echo "# $jar.jar"; limit 60 java -jar $jar.jar 2>&1 | head -1 | cut -c1-160 | sed 's/^/JVM: /'
  b $jar.jar -o $jar && run 10 ./$jar
done
echo "## a damaged manifest, no --main-class"
python3 "$HERE/zipgen.py" nomanifest.jar cls META-INF/MANIFEST.MF
limit 60 java -jar nomanifest.jar 2>&1 | head -1 | cut -c1-160 | sed 's/^/JVM: /'
b nomanifest.jar -o m
cd ..

echo; echo "## a class annotation with an unknown element tag, --reflection=full"
mkdir -p a/src a/cls && cd a || exit 1
cat > src/Main.java <<'J'
import java.lang.annotation.*;

@Main.Mark("x")
public class Main {
    @Retention(RetentionPolicy.RUNTIME) @interface Mark { String value(); }
    public static void main(String[] args) {
        System.out.println("annotations: " + Main.class.getAnnotations().length);
    }
}
J
javac --release 21 -d cls src/Main.java || exit 1
cp -r cls good
python3 - cls/Main.class <<'P'
import sys
data = bytearray(open(sys.argv[1], "rb").read())
name = b"RuntimeVisibleAnnotations"
# constant pool index of the attribute name
at, index, count = 10, 1, int.from_bytes(data[8:10], "big")
while index < count:
    tag = data[at]
    if tag == 1:
        length = int.from_bytes(data[at + 1:at + 3], "big")
        if bytes(data[at + 3:at + 3 + length]) == name:
            break
        at += 3 + length
    else:
        at += {3: 5, 4: 5, 5: 9, 6: 9, 7: 3, 8: 3, 9: 5, 10: 5, 11: 5, 12: 5, 15: 4, 16: 3, 17: 5, 18: 5, 19: 3, 20: 3}[tag]
        index += tag in (5, 6)
    index += 1
attribute = data.rindex(index.to_bytes(2, "big") + (11).to_bytes(4, "big"))
# u2 name, u4 length, u2 annotations, u2 type, u2 pairs, u2 element name, u1 tag
assert data[attribute + 14] == ord("s")
data[attribute + 14] = ord("x")
open(sys.argv[1], "wb").write(data)
P
for dir in good cls; do
  echo "# $dir"; limit 60 java -cp $dir Main 2>&1 | grep -m1 -E 'annotations|Error|Exception' | cut -c1-160 | sed 's/^/JVM: /'
  b --reflection=full --main-class Main $dir -o $dir.bin && run 10 ./$dir.bin
done
cd ..

echo; echo "## a clang whose --version fails"
mkdir -p c/cls && cd c || exit 1
echo 'public class Main { public static void main(String[] a) { System.out.println("ok"); } }' > Main.java
javac --release 21 -d cls Main.java || exit 1
printf '#!/bin/sh\n[ "$1" = --version ] && exit 1\nexec /usr/bin/clang "$@"\n' > clang && chmod +x clang
run 600 "$SB" build -v --cache-dir cache --clang "$PWD/clang" --main-class Main cls -o app 2>&1 | grep -i -E 'clang|warning|exit' | head -5
run 600 "$SB" version --clang "$PWD/clang" | grep -i -E 'clang|exit'
run 10 ./app
