#!/bin/bash
# SEC-008: values declared java.lang.Object used where another type is needed.
# The JVM verifier rejects every case but the control.
NAME=sec008; . "$(dirname "$0")/env.sh"
for case in control integer-receiver object-receiver object-argument object-field object-return; do
  echo "## $case"
  python3 "$HERE/classgen.py" "$case" "$case" || exit 1
  limit 60 java -cp "$case" Main 2>&1 | grep -E 'VerifyError|Bad type|control ok|Exception' | head -3 | sed 's/^/JVM: /'
  run 600 "$SB" build --cache-dir cache --main-class Main "$case" -o "$case.bin"
  [ -x "$case.bin" ] && run 20 "./$case.bin"
done
echo "## gaps that docs/java-base-roadmap.md lists (built only, not run)"
for case in byte-array uninitialized; do
  echo "## $case"
  python3 "$HERE/classgen.py" "$case" "$case" || exit 1
  limit 60 java -cp "$case" Main 2>&1 | grep -E 'VerifyError|Bad type|Exception' | head -2 | sed 's/^/JVM: /'
  run 600 "$SB" build --cache-dir cache --main-class Main "$case" -o "$case.bin"
done
