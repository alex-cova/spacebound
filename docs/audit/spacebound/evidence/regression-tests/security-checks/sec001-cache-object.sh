#!/bin/bash
# SEC-001, SEC-019, SEC-021: what a build does with a changed cache entry.
NAME=sec001; . "$(dirname "$0")/env.sh"
mkdir src cls
cat > src/Hello.java <<'J'
public class Hello {
    public static void main(String[] args) { System.out.println("hello 0"); }
}
J
javac --release 21 -d cls src/Hello.java && jar --create --file hello.jar --main-class Hello -C cls . || exit 1
build() { run 300 "$SB" build --cache-dir cache hello.jar "$@"; }
misses() { python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print("object layer:",d["cache_layers"]["object"]);print("module_miss_reasons:",d.get("module_miss_reasons"))' "$1"; }
# patch FILE OLD NEW: same-length, in-place change of a read-only cache file.
patch() { chmod u+w "$1" && python3 -c 'import sys
p,old,new=sys.argv[1],sys.argv[2].encode(),sys.argv[3].encode()
b=open(p,"rb").read(); assert len(old)==len(new) and old in b, "pattern not found"
open(p,"r+b").write(b.replace(old,new))' "$1" "$2" "$3" && chmod u-w "$1"; }

build -o app1; run 10 ./app1
obj=$(grep -l 'hello 0' cache/objects/*/*.o); entry="${obj%.o}"
echo "entry holding the string: ${obj#$W/}"

echo; echo "## 1. five bytes changed in place, digest left alone"
patch "$obj" 'hello 0' 'jello 0'
echo "$ spacebound build --cache-dir cache hello.jar -o app2 --stats-json s2.json"
limit 300 "$SB" build --cache-dir cache hello.jar -o app2 --stats-json s2.json 2>err2.txt; echo "[exit $?] stderr bytes: $(wc -c < err2.txt | tr -d ' ')"
run 10 ./app2; misses s2.json
echo "entry holds 'hello 0' again: $(grep -c 'hello 0' "$obj")"

echo; echo "## 2. entry overwritten with random bytes of the same size"
chmod u+w "$obj"; dd if=/dev/urandom of="$obj" bs=1 count="$(stat -f %z "$obj")" conv=notrunc 2>/dev/null; chmod u-w "$obj"
echo "$ spacebound build --cache-dir cache hello.jar -o app3   (stderr only)"
limit 300 "$SB" build --cache-dir cache hello.jar -o app3 2>err3.txt; echo "[exit $?]"
echo "stderr bytes: $(wc -c < err3.txt | tr -d ' ')"; cat err3.txt; run 10 ./app3

echo; echo "## 3. digest file removed"
rm -f "$entry.sha256"; build -o app4 --stats-json s4.json; misses s4.json; run 10 ./app4

echo; echo "## 4. (SEC-019) object and digest changed together by a cache writer"
patch "$obj" 'hello 0' 'jello 0'
chmod u+w "$entry.sha256" 2>/dev/null
shasum -a 256 "$obj" | cut -d' ' -f1 | tr -d '\n' > "$entry.sha256"
build -o app5; run 10 ./app5

echo; echo "## 5. (SEC-019) cache root writable by everyone"
rm -rf cache; build -o app6 >/dev/null; chmod -R a+rwX cache; ls -ld cache | cut -c1-10
rm app6; limit 300 "$SB" build --cache-dir cache hello.jar -o app7 2>err7.txt; echo "[exit $?] stderr bytes: $(wc -c < err7.txt | tr -d ' ')"; cat err7.txt
chmod -R go-w cache
