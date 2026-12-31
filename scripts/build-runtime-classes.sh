#!/bin/bash
# Compiles runtime/java, for java.base, and the directories with the name of another module to runtime/classes. Run it
# with JDK 21 after a change to those sources. With --check, it only tells whether the classes are current.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
compile() {
    find "$2" -name '*.java' -print0 | sort -z | xargs -0 javac -g:source,lines -nowarn -Xlint:-options \
        --patch-module "$1=$2" -d "$OUT"
}
# runtime/stubs declares classes of newer JDKs that runtime/java names. They are compiled
# against and then dropped: a program gets the JDK's own.
find runtime/java runtime/stubs/java.base -name '*.java' -print0 | sort -z | xargs -0 javac -g:source,lines \
    -nowarn -Xlint:-options --patch-module "java.base=runtime/java:runtime/stubs/java.base" -d "$OUT"
(cd runtime/stubs/java.base && find . -name '*.java') | while read -r stub; do
    rm "$OUT/${stub%.java}".class
done
# runtime/classes/jdk<release> replaces what is above for that release and newer.
# JDK 22 added a StackWalker option, which JDK 21 must not have.
mkdir -p "$OUT/java22/java/lang"
sed 's/^        RETAIN_CLASS_REFERENCE,$/&\
        DROP_METHOD_INFO,/' runtime/java/java/lang/StackWalker.java > "$OUT/java22/java/lang/StackWalker.java"
javac -g:source,lines -nowarn -Xlint:-options --patch-module "java.base=$OUT/java22:runtime/java" -implicit:none \
    -d "$OUT/jdk22" "$OUT/java22/java/lang/StackWalker.java"
rm -rf "$OUT/java22"
# JDK 24 interrupts blocked I/O in two calls, and has the kind of callable that ScopedValue, final from 25 on,
# runs.
find runtime/java24 -name '*.java' -print0 | sort -z | xargs -0 javac -g:source,lines -nowarn -Xlint:-options \
    --patch-module "java.base=runtime/java24:runtime/stubs/java.base24" -implicit:none -d "$OUT/jdk24"
# JDK 25 splits the console's input and output charsets.
find runtime/java25 -name '*.java' -print0 | sort -z | xargs -0 javac -g:source,lines -nowarn -Xlint:-options \
    --patch-module "java.base=runtime/java25:runtime/stubs/java.base25:runtime/stubs/java.base" -implicit:none -d "$OUT/jdk25"
# JDK 26 renamed a class that a replacement names.
find runtime/java26 -name '*.java' -print0 | sort -z | xargs -0 javac -g:source,lines -nowarn -Xlint:-options \
    --patch-module "java.base=runtime/java26:runtime/java:runtime/stubs/java.base" -implicit:none -d "$OUT/jdk26"
compile java.management runtime/java.management
compile jdk.management runtime/jdk.management
compile jdk.security.auth runtime/jdk.security.auth

# A directory that held only stubs is empty now, and git keeps none.
find "$OUT" runtime/classes -mindepth 1 -type d -empty -delete

if [ "${1:-}" = "--check" ]; then
    diff -r "$OUT" runtime/classes || {
        echo "runtime/classes does not match runtime/java. Run scripts/build-runtime-classes.sh" >&2
        exit 1
    }
    echo "runtime/classes matches its sources"
    exit
fi
mkdir -p runtime/classes
find runtime/classes -name '*.class' -delete
cp -R "$OUT/." runtime/classes/
