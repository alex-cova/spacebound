#!/bin/bash
# Run every check, or the ones named, and keep each output in results/.
here="$(cd "$(dirname "$0")" && pwd)"
scratch="${SCRATCH:-/var/tmp/sb-audit2/work/security}"
mkdir -p "$here/results" "$scratch"
[ $# -gt 0 ] || set -- "$here"/[sdm]*.sh
for script in "$@"; do
  script="$here/$(basename "$script")"
  name="$(basename "$script" .sh)"
  SCRATCH="$scratch" bash "$script" 2>&1 \
    | sed -e "s#/private$scratch#\$SCRATCH#g" -e "s#$scratch#\$SCRATCH#g" \
          -e "s#/var/folders/[^ :']*/T/#\$TMPDIR/#g" -e "s#/private\$TMPDIR#\$TMPDIR#g" \
    > "$here/results/$name.txt"
  printf '%-28s %s lines\n' "$name" "$(wc -l < "$here/results/$name.txt" | tr -d ' ')"
done
