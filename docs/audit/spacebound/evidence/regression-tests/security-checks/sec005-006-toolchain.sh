#!/bin/bash
# SEC-005: a compiler behind a fixed wrapper changes. SEC-006: JDK discovery
# with a long CLASSPATH and no JAVA_HOME.
NAME=sec005-006; . "$(dirname "$0")/env.sh"
mkdir cls
echo 'public class Main { public static void main(String[] a) { System.out.println("ok"); } }' > Main.java
javac --release 21 -d cls Main.java || exit 1
printf '#!/bin/sh\n[ "$1" = --version ] && exec echo "wrapper clang $(cat "%s")"\nexec /usr/bin/clang "$@"\n' "$W/version" > clang
chmod +x clang

echo "## SEC-005"
for version in 1 2; do
  echo $version > version
  run 600 "$SB" build -v --cache-dir cache --clang "$W/clang" --main-class Main cls -o app --stats-json s.json | grep -E 'clang version|up to date|^\$|exit'
  python3 -c 'import json;print("object layer:",json.load(open("s.json"))["cache_layers"]["object"])'
done

echo "## SEC-006"
long=$(python3 -c 'print(":".join("/nonexistent/entry/%05d" % i for i in range(5000)))')
echo "CLASSPATH: ${#long} bytes, JAVA_HOME unset"
echo "$ env -u JAVA_HOME CLASSPATH=<long> spacebound build --no-cache --main-class Main cls -o app2"
start=$(date +%s)
limit 120 env -u JAVA_HOME CLASSPATH="$long" "$SB" build --no-cache --main-class Main cls -o app2; echo "[exit $?]"
echo "took $(( $(date +%s) - start )) s"
run 10 ./app2
