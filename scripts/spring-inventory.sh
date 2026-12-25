#!/usr/bin/env bash
# Build and run programs that use Spring's dependency injection, or count what
# keeps one from building.
# Usage: scripts/spring-inventory.sh <directory with the jars> [build flags...]
# The jars: spring-core, -beans, -context, -aop and -expression, plus
# commons-logging and jspecify. studio.Studio and depot.Depot also need
# aspectjweaver, and are skipped without it. docs/spring.md lists the measured versions.
# PROGRAMS picks main classes. Exits with 1 if one prints something else than on
# the JVM. Not in scripts/ci.sh, because the jars are not in the repository.
set -euo pipefail
[ $# -ge 1 ] || { sed -n '2,9s/^# //p' "$0"; exit 2; }
JARS=$(cd "$1" && pwd); shift
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
OUT=/tmp/spacebound-spring-inventory
rm -rf "$OUT"; mkdir -p "$OUT"
CP=$(printf '%s:' "$JARS"/*.jar)
fail=0
for main in ${PROGRAMS:-DiProbe shop.Shop cafe.Cafe bakery.Bakery gym.Gym lab.Lab studio.Studio depot.Depot}; do
  if [[ "$main" = studio.Studio || "$main" = depot.Depot ]] && ! compgen -G "$JARS/aspectjweaver-*.jar" >/dev/null; then
    echo "skip $main: no aspectjweaver jar"; continue
  fi
  dir=$OUT/$main; mkdir -p "$dir/classes"
  source=${main//.//}
  javac -parameters --release 17 -cp "$CP" -d "$dir/classes" "fixtures/spring/probe/$source.java"
  if [ "$source" != "$main" ]; then
    (cd fixtures/spring/probe && find "${source%/*}" -name '*.properties' -exec cp {} "$dir/classes/${source%/*}/" \;)
  fi
  java -cp "$dir/classes:$CP" "$main" >"$dir/jvm.out" 2>"$dir/jvm.err"

  # These need subclasses that Spring makes.
  options=()
  case "$main" in bakery.Bakery | lab.Lab | studio.Studio) options=(--spring-classes) ;; esac
  if "$SPACEBOUND" build -o "$dir/program" --main-class "$main" --missing-classes=runtime --reflection=app ${options[@]+"${options[@]}"} "$@" \
    "$dir/classes" "$JARS"/*.jar >"$dir/build.log" 2>&1; then
    status=0; "$dir/program" >"$dir/native.out" 2>"$dir/native.err" || status=$?
    if [ "$status" = 0 ] && diff "$dir/jvm.out" "$dir/native.out"; then
      echo "ok $main"
    else
      echo "FAIL $main (exit $status)"; head -20 "$dir/native.err"; fail=1
    fi
    continue
  fi
  echo "FAIL $main: the build failed"; fail=1
  # One diagnostic a line: "<class>.<method><descriptor> [@offset]: <message>".
  sed 's/^Error: //' "$dir/build.log" | grep -E '^[^ ]+\([^ ]*\)[^ ]*( @[0-9]+)?: ' >"$dir/errors" || {
    tail -20 "$dir/build.log"; continue
  }
  echo "$(wc -l <"$dir/errors" | tr -d ' ') build errors, in $dir/errors. Most common:"
  sed -E 's/^[^ ]+( @[0-9]+)?: //' "$dir/errors" | sort | uniq -c | sort -rn | sed -n 1,15p
done
exit $fail
