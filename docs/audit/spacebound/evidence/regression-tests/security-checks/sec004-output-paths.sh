#!/bin/bash
# SEC-004, DX-003: output and stats paths that name an input or cannot be written.
NAME=sec004; . "$(dirname "$0")/env.sh"
mkdir src cls dep
cat > src/Util.java <<'J'
public class Util { public static int twice(int x) { return 2 * x; } }
J
cat > src/Hello.java <<'J'
public class Hello {
    public static void main(String[] args) { System.out.println("twice " + Util.twice(21)); }
}
J
javac --release 21 -d dep src/Util.java && javac --release 21 -d cls -cp dep src/Hello.java || exit 1
jar --create --file dep.jar -C dep . && jar --create --file app.jar --main-class Hello -C cls . \
  && jar --create --file both.jar --main-class Hello -C cls . -C dep . || exit 1
id() { printf '  %-12s %s  %s\n' "$1" "$(shasum -a 256 "$1" | cut -c1-12)" "$(file -b "$1" | cut -c1-40)"; }
B() { run 600 "$SB" "$@"; }

echo "## build"
cp both.jar in.jar; id in.jar
B build --cache-dir cache in.jar -o in.jar
B build --cache-dir cache in.jar -o app --stats-json in.jar
ln in.jar hard.jar; B build --cache-dir cache in.jar -o hard.jar
mkdir d && cp cls/Hello.class dep/Util.class d/
B build --cache-dir cache --main-class Hello d -o d/Hello.class
id in.jar

echo; echo "## lib: --stats-json names an input jar"
cp dep.jar victim-lib.jar; id victim-lib.jar
B lib --cache-dir cache --name out --root 'Util.twice(I)I' --stats-json victim-lib.jar victim-lib.jar
id victim-lib.jar; echo "  first bytes: $(head -c 40 victim-lib.jar | LC_ALL=C tr -cd '[:print:]')"

echo; echo "## lib: --name matches the --lib archive"
B lib --cache-dir cache --name base dep
id base.a; id base.sbmeta
python3 -c 'import json;print("  classes in base.sbmeta:",[c["name"] for c in json.load(open("base.sbmeta"))["classes"]])'
B lib --cache-dir cache --name base --lib base.sbmeta cls
id base.a; id base.sbmeta
python3 -c 'import json;print("  classes in base.sbmeta:",[c["name"] for c in json.load(open("base.sbmeta"))["classes"]])'

echo; echo "## pack create: --stats-json names an input jar"
cp dep.jar victim-pack.jar; id victim-pack.jar
B pack create --cache-dir cache --name p --root 'Util.twice(I)I' --stats-json victim-pack.jar victim-pack.jar
id victim-pack.jar; echo "  first bytes: $(head -c 40 victim-pack.jar | LC_ALL=C tr -cd '[:print:]')"

echo; echo "## stats path in a directory that does not exist (DX-003)"
B build --cache-dir cache both.jar -o app --stats-json no-dir/s.json
B lib --cache-dir cache --name late --stats-json no-dir/s.json dep
ls late.a late.sbmeta 2>&1
B pack create --cache-dir cache --name q --stats-json no-dir/s.json dep
B pack list --cache-dir cache
