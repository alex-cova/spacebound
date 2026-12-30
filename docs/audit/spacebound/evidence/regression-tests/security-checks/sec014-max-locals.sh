#!/bin/bash
# SEC-014: an instance method that declares max_locals 0.
NAME=sec014; . "$(dirname "$0")/env.sh"
python3 "$HERE/classgen.py" max-locals-0 cls || exit 1
limit 60 java -cp cls Main 2>&1 | grep -E 'Error' | head -2 | sed 's/^/JVM: /'
echo "$ spacebound build --no-cache --main-class Main cls -o app"
python3 "$HERE/watchdog.py" --seconds 120 -- "$SB" build --no-cache --main-class Main cls -o app >out.txt 2>err.txt
status=$?
echo "[exit $status]"
echo "compiler stdout: $(wc -c < out.txt | tr -d ' ') bytes"
echo "compiler stderr (the watchdog line included):"; cut -c1-200 err.txt
ls app 2>&1
