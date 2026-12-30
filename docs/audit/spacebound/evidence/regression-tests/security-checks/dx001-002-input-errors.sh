#!/bin/bash
# DX-001: a jar class that cannot be read. DX-002: a jar that is not a jar.
NAME=dx001-002; . "$(dirname "$0")/env.sh"
mkdir -p src cls bad/trunc bad/garbage bad/v72 bad/nested/lib
echo 'public class Helper { static String greet() { return "hi"; } }' > src/Helper.java
echo 'public class Main { public static void main(String[] a) { System.out.println(Helper.greet()); } }' > src/Main.java
javac --release 21 -d cls src/*.java || exit 1
for d in trunc garbage v72; do cp cls/Main.class bad/$d/; done
head -c 60 cls/Helper.class > bad/trunc/Helper.class
printf 'not a class file' > bad/garbage/Helper.class
cp cls/Helper.class bad/v72/ && printf '\x48' | dd of=bad/v72/Helper.class bs=1 seek=7 conv=notrunc 2>/dev/null
for d in trunc garbage v72; do jar --create --file $d.jar --main-class Main -C bad/$d . || exit 1; done
jar --create --file good.jar --main-class Main -C cls .
echo 'not a jar' > bad/nested/lib/bad.jar && cp cls/*.class bad/nested/ \
  && jar --create --file nested.jar --main-class Main -C bad/nested . || exit 1
echo 'this is not a zip file' > fake.jar; : > empty.jar
head -c $(( $(stat -f %z good.jar) / 2 )) good.jar > cut.jar

b() { run 600 "$SB" build --no-cache "$@" -o app; }
echo "## DX-001"
b trunc.jar; b --missing-classes=runtime trunc.jar; b garbage.jar; b v72.jar
echo "## DX-002"
b fake.jar; b empty.jar; b cut.jar; b nested.jar
