#!/bin/bash
# SEC-002, SEC-020: what cache clean and pruning do with a directory.
NAME=sec002-020; . "$(dirname "$0")/env.sh"
b() { run 600 "$SB" "$@"; }
files() { find "$1" -type f ! -name CACHEDIR.TAG | sort | tr '\n' ' '; echo; }

echo "## a project given as the cache directory"
mkdir -p proj/builds proj/objects proj/src
echo x > proj/builds/release.sh; echo x > proj/objects/notes.txt; echo x > proj/src/main.c
b cache clean --cache-dir proj --dry-run; b cache clean --cache-dir proj; b clean --cache-dir proj
b pack clean --cache-dir proj
files proj

echo "## a directory with only packs/ and layout/ (their contents are not checked)"
mkdir -p other/packs other/layout && echo x > other/packs/mine.txt && echo x > other/layout/plan.txt
b cache clean --cache-dir other; files other

echo "## SEC-020: an unmarked cache that holds builds/digests-<key>.txt"
mkdir -p old/builds cls && echo x > old/builds/digests-0123.txt
echo 'public class Main { public static void main(String[] a) { System.out.println("ok"); } }' > Main.java
javac --release 21 -d cls Main.java || exit 1
b build --cache-dir old --main-class Main cls -o app
ls old/CACHEDIR.TAG 2>&1
b cache clean --cache-dir old
