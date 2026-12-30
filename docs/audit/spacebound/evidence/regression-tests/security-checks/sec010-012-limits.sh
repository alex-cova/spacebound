#!/bin/bash
# SEC-010: huge counts in a reachability summary. SEC-011: limits on nested
# archives. SEC-012: a short EnclosingMethod attribute.
NAME=sec010-012; . "$(dirname "$0")/env.sh"
watched() { python3 "$HERE/watchdog.py" --seconds 600 --mb 2048 -- "$SB" "$@" 2>&1 | cut -c1-250; echo "[exit ${PIPESTATUS[0]}]"; }
mkdir src cls
echo 'public class Main { public static void main(String[] a) { System.out.println("v1"); } }' > src/Main.java
javac --release 21 -d cls src/Main.java || exit 1

echo "## SEC-010: string count 0xFFFFFFFF in a summary"
run 600 "$SB" build --cache-dir cache --main-class Main cls -o app
for f in cache/reachability/summaries/*.bin; do printf '\xff\xff\xff\xff' | dd of="$f" bs=1 seek=8 conv=notrunc 2>/dev/null; done
sed -i '' 's/v1/v2/' src/Main.java && javac --release 21 -d cls src/Main.java || exit 1
watched build --cache-dir cache --main-class Main cls -o app --stats-json s.json
python3 -c 'import json;print("reachability layer:",json.load(open("s.json"))["cache_layers"]["reachability"])'
run 10 ./app

echo; echo "## SEC-011: a nested entry that declares 513 MiB, and 4097 nested jars"
python3 - <<'P'
import io, zipfile
empty = io.BytesIO(); zipfile.ZipFile(empty, "w").close()
with zipfile.ZipFile("big.jar", "w", zipfile.ZIP_DEFLATED) as out:
    out.write("cls/Main.class", "Main.class")
    with out.open("lib/huge.jar", "w", force_zip64=True) as entry:
        for _ in range(513):
            entry.write(bytes(1 << 20))
with zipfile.ZipFile("many.jar", "w") as out:
    out.write("cls/Main.class", "Main.class")
    for i in range(4097):
        out.writestr("lib/%04d.jar" % i, empty.getvalue())
P
ls -l big.jar many.jar | awk '{print $NF ": " $5 " bytes"}'
for jar in big many; do
  echo "$ spacebound build --no-cache --main-class Main $jar.jar -o $jar"
  /usr/bin/time -l -o time.txt "$SB" build --no-cache --main-class Main $jar.jar -o $jar 2>&1 | cut -c1-250
  echo "[exit ${PIPESTATUS[0]}]"
  awk '/maximum resident set size/ {printf "maximum resident set: %d MB\n", $1 / 1048576}' time.txt
done

echo; echo "## SEC-012: a 2-byte EnclosingMethod"
python3 "$HERE/classgen.py" short-enclosing e || exit 1
limit 60 java -cp e Main 2>&1 | head -2 | sed 's/^/JVM: /'
run 600 "$SB" build --no-cache --main-class Main e -o app3
