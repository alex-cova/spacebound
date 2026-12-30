#!/bin/bash
# SEC-016: class files that no single compilation produces, left by an
# inheritance change: A extends B and B extends A, and the same for interfaces.
# The watchdog stops the compiler at 1500 MB or 30 s.
NAME=sec016; . "$(dirname "$0")/env.sh"
mkdir -p v1 v2 classes interfaces
printf 'public class A extends B {}\nclass B {}\n' > v1/A.java
printf 'public class B extends A {}\nclass A {}\n' > v2/B.java
printf 'public interface I extends J {}\ninterface J {}\n' > v1/I.java
printf 'public interface J extends I {}\ninterface I {}\n' > v2/J.java
echo 'public class Main { public static void main(String[] a) { Object o = new A(); System.out.println(o != null); } }' > v1/Main.java
echo 'public class Main { static class C implements I {} public static void main(String[] a) { System.out.println(new C() instanceof J); } }' > v1/MainI.java
javac --release 21 -d v1/a v1/A.java v1/Main.java && javac --release 21 -d v2/b v2/B.java || exit 1
cp v1/a/Main.class v1/a/A.class v2/b/B.class classes/
mv v1/MainI.java v1/Main.java
javac --release 21 -d v1/i v1/I.java v1/Main.java && javac --release 21 -d v2/j v2/J.java || exit 1
cp v1/i/Main*.class v1/i/I.class v2/j/J.class interfaces/
for dir in classes interfaces; do
  echo "## $dir: $(ls $dir | tr '\n' ' ')"
  limit 60 java -cp $dir Main 2>&1 | grep -E 'Error|true|false' | head -2 | sed 's/^/JVM: /'
  echo "$ spacebound build --no-cache --main-class Main $dir -o app"
  python3 "$HERE/watchdog.py" --seconds 30 --mb 1500 -- "$SB" build --no-cache --main-class Main $dir -o app 2>&1 | cut -c1-200
  echo "[exit ${PIPESTATUS[0]}]"
  [ -x app ] && run 10 ./app; rm -f app
done
