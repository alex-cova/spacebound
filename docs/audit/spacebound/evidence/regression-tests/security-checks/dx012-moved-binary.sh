#!/bin/bash
# DX-012: a compiler copied, or linked, away from its resource bundle.
NAME=dx012; . "$(dirname "$0")/env.sh"
mkdir -p copy link src cls
cp "$SB" copy/spacebound && ln -s "$SB" link/spacebound || exit 1
echo 'public class Main { public static void main(String[] a) { System.out.println("ok"); } }' > src/Main.java
javac --release 21 -d cls src/Main.java || exit 1
watched() { run 120 "$1" watch --once --no-run --cache-dir cache --main-class Main -o app cls; }
echo "## copied binary, no bundle next to it"
run 60 "$W/copy/spacebound" build --cache-dir cache --main-class Main cls -o app
watched "$W/copy/spacebound"
echo "## symlink to the binary"
run 600 "$W/link/spacebound" build --cache-dir cache --main-class Main cls -o app
watched "$W/link/spacebound"
