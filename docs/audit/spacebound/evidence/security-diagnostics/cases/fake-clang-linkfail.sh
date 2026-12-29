#!/bin/bash
# Clang stand-in for the link-failure case: forwards every call to the real
# Clang, except the final link (an `-o` that names `<output>.tmp.<pid>`),
# where it writes a few garbage bytes to the output and fails like ld does.
out=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then out="$a"; fi
  prev="$a"
done
case "$out" in
  *.tmp.*)
    printf 'partial' > "$out"
    echo "ld: simulated link failure for audit (undefined symbol _audit_missing)" >&2
    exit 1
    ;;
esac
exec /usr/bin/clang "$@"
