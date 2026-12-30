#!/bin/bash
# DX-009: messages that still omit a line, a cause or a fix.
NAME=dx009; . "$(dirname "$0")/env.sh"
mkdir -p src cls
echo 'public class Gone { static String hi() { return "hi"; } }' > src/Gone.java
echo 'public class Main { public static void main(String[] a) { if (a.length > 0) System.out.println(Gone.hi()); } }' > src/Main.java
javac --release 21 -d cls src/*.java && rm cls/Gone.class || exit 1
echo 'public class Util { public static int one() { return 1; } }' > src/Util.java
mkdir u && javac --release 21 -d u src/Util.java && jar --create --file util.jar -C u . || exit 1
b() { run 600 "$SB" "$@"; }

echo "## 1. one missing class"
b build --no-cache --missing-classes=runtime --main-class Main cls -o app
echo "## 2. a .sbmeta that is valid JSON of the wrong shape, and one that is not JSON"
echo '{}' > empty.sbmeta; echo 'nonsense' > text.sbmeta
b build --no-cache --lib empty.sbmeta --main-class Main cls -o app
b build --no-cache --lib text.sbmeta --main-class Main cls -o app
echo "## 3. lib errors carry a second prefix"
b lib --no-cache --name u util.jar
echo "## 4. a verifier error in a method with a line number table"
python3 "$HERE/classgen.py" underflow v || exit 1
javap -c -l v/Main.class 2>/dev/null | grep -E 'line 7|pop'
b build --no-cache --main-class Main v -o app
echo "## 5. a lib that needs a JDK class, without --default-jdk"
printf 'import java.util.ArrayList;\npublic class Lists { public static int size() { return new ArrayList<String>().size(); } }\n' > src/Lists.java
mkdir l && javac --release 21 -d l src/Lists.java || exit 1
b lib --no-cache --name l l
