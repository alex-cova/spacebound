#!/bin/bash
# SEC-007, DX-006: -j values, and the threads a build uses with a huge one.
NAME=sec007; . "$(dirname "$0")/env.sh"
mkdir src cls
for i in $(seq 1 24); do
  printf 'public class C%s { static int f(int x) { return x + %s; } }\n' "$i" "$i" > "src/C$i.java"
done
{ echo 'public class Main { public static void main(String[] a) { int s = 0;'
  for i in $(seq 1 24); do echo "  s = C$i.f(s);"; done
  echo '  System.out.println(s); } }'; } > src/Main.java
javac --release 21 -d cls src/*.java && jar --create --file m.jar --main-class Main -C cls . || exit 1
echo "host: $(sysctl -n hw.activecpu) active processors"
for j in 0 -3 abc; do run 60 "$SB" build --no-cache -j "$j" m.jar -o bad; done
for j in 1 default 100000; do
  flags=(); [ "$j" = default ] || flags=(-j "$j")
  echo "## -j $j"
  python3 "$HERE/watchdog.py" --seconds 600 --threads -- \
    "$SB" build --no-cache "${flags[@]}" m.jar -o app --stats-json s.json 2>&1
  python3 -c 'import json;print("jobs_effective:",json.load(open("s.json")).get("jobs_effective"))'
  run 10 ./app
done
echo "## lib and pack create with -j 100000"
run 600 "$SB" lib --no-cache --name l -j 100000 cls
run 600 "$SB" pack create --cache-dir cache --name p -j 100000 cls
