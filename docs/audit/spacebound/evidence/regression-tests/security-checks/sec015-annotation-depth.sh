#!/bin/bash
# SEC-015: a class annotation whose value is deeply nested arrays. The classes
# are generated here and never stored in the repository.
NAME=sec015; . "$(dirname "$0")/env.sh"
for depth in 20000 40000; do
  echo "## depth $depth"
  python3 "$HERE/classgen.py" deep-annotation d$depth $depth || exit 1
  ls -l d$depth/Main.class | awk '{print "class file: " $5 " bytes"}'
  limit 60 java -cp d$depth Main 2>&1 | head -2 | sed 's/^/JVM: /'
  for cache in --no-cache "--cache-dir cache$depth"; do
    echo "$ spacebound build $cache --main-class Main d$depth -o app"
    python3 "$HERE/watchdog.py" --seconds 120 --mb 4096 -- \
      "$SB" build $cache --main-class Main d$depth -o app 2>&1 | cut -c1-200
    echo "[exit ${PIPESTATUS[0]}]"
    [ -x app ] && run 10 ./app && rm app
  done
done
