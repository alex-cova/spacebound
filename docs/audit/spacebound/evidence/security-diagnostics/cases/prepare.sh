#!/bin/bash
# Compile the audit inputs (well-formed and benignly malformed) into $W.
set -euo pipefail
source "$(dirname "$0")/env.sh"
SRC="$CASES/src"
rm -rf "$W/in"; mkdir -p "$W/in"; cd "$W/in"

jc() { local out="$1"; shift; mkdir -p "$out"; javac --release 21 -d "$out" "$@"; }

jc classes/hello "$SRC/hello/Hello.java"
jc classes/unresolved "$SRC/unresolved/Main.java" "$SRC/unresolved/Helper.java"
jc classes/dup1 "$SRC/dup/Dup.java"
jc classes/dup2 "$SRC/dup/Dup.java"
jc classes/twomain "$SRC/twomain/A.java" "$SRC/twomain/B.java"
jc classes/nomain "$SRC/nomain/NoMain.java"
jc classes/checks "$SRC/checks/Checks.java"
mkdir -p classes/v27
"$JDK27/bin/javac" --release 27 -d classes/v27 "$SRC/v27/New.java"
"$JDK27/bin/javac" --release 27 -d classes/v27-helper "$SRC/unresolved/Helper.java"

# Jars
jar --create --file hello.jar --main-class Hello -C classes/hello .
jar --create --file hello-nomanifest.jar --no-manifest -C classes/hello .
jar --create --file dup1.jar -C classes/dup1 .
jar --create --file dup2.jar -C classes/dup2 .
jar --create --file v27.jar --main-class New -C classes/v27 .

# Unresolved reference: Main without Helper
mkdir -p unresolved-only && cp classes/unresolved/Main.class unresolved-only/
jar --create --file unresolved-only.jar --main-class Main -C unresolved-only .

# Text file named .jar, and an empty .jar
echo "this is not a zip file" > fake.jar
: > empty.jar

# Truncated class file (directory input and jar input)
mkdir -p trunc-dir && head -c 100 classes/hello/Hello.class > trunc-dir/Hello.class
mkdir -p trunc-helper && cp classes/unresolved/Main.class trunc-helper/ \
  && head -c 60 classes/unresolved/Helper.class > trunc-helper/Helper.class
jar --create --file trunc-helper.jar --main-class Main -C trunc-helper .
# Same, but the truncated class is never reached by main (args.length == 0 path still names it)
# Garbage (non-class bytes) as Helper.class
mkdir -p garbage-helper && cp classes/unresolved/Main.class garbage-helper/ \
  && printf 'not a class file at all' > garbage-helper/Helper.class
jar --create --file garbage-helper.jar --main-class Main -C garbage-helper .

# Version mix: Main (Java 21) + Helper compiled for Java 27, in a jar and in a dir
mkdir -p v27-helper && cp classes/unresolved/Main.class v27-helper/ && cp classes/v27-helper/Helper.class v27-helper/
jar --create --file v27-helper.jar --main-class Main -C v27-helper .

# Nested jars: Hello at nesting depth 1, 8, 9 and 10 (outer jar is depth 0)
cp hello.jar nest0.jar
prev=nest0.jar
for i in $(seq 1 10); do
  rm -rf nestdir && mkdir -p nestdir/lib && cp "$prev" "nestdir/lib/inner$i.jar"
  jar --create --file "nest$i.jar" --no-manifest -C nestdir .
  prev="nest$i.jar"
done
rm -rf nestdir

# A jar that contains a text file named lib/bad.jar next to a good class
mkdir -p badnested/lib && cp classes/hello/Hello.class badnested/ && echo "not a jar" > badnested/lib/bad.jar
jar --create --file badnested.jar --main-class Hello -C badnested .

echo prepared in "$W/in"
