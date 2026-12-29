#!/bin/bash
# Documented-unsupported features: is the result a build error or a runtime
# trap that names the call, and never a silent wrong result? JVM output is
# recorded next to the native one.
source "$(dirname "$0")/env.sh"
set -u
U="$W/unsupported"; rm -rf "$U"; mkdir -p "$U"
LOG="$RAW/unsupported.log"; : > "$LOG"
for src in "$CASES"/src/unsupported/*.java; do
  name=$(basename "$src" .java)
  mkdir -p "$U/$name"; javac --release 21 -d "$U/$name" "$src"
  jvm=$(java -cp "$U/$name" "$name" 2>&1 | head -3 | tr '\n' ' ' | cut -c1-200)
  for mode in default reflection-app nodefault; do
    case $mode in
      default) extra=() ;;
      reflection-app) extra=(--reflection=app) ;;
      nodefault) extra=(--no-default-jdk) ;;
    esac
    "$SB" build --no-cache -j 4 "${extra[@]}" --main-class "$name" "$U/$name" -o "$U/$name-$mode" >"$U/$name-$mode.out" 2>&1
    st=$?
    line="$name [$mode] build exit=$st: $(grep -v '^spacebound: keeping' "$U/$name-$mode.out" | head -3 | tr '\n' ' ' | cut -c1-260)"
    if [ $st -eq 0 ]; then
      "$U/$name-$mode" >"$U/$name-$mode.run" 2>&1; rs=$?
      line="$line | run exit=$rs: $(head -6 "$U/$name-$mode.run" | tr '\n' ' ' | cut -c1-260)"
    fi
    echo "$line" | sed "s#$W#\$W#g" | tee -a "$LOG"
  done
  echo "   JVM: $jvm" | tee -a "$LOG"
done
