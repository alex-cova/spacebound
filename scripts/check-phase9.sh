#!/usr/bin/env bash
# Phase-9 gate (dev-only: needs javac, java, python3, and a JDK with jmods).
# Compiles a slice of the real OpenJDK ArrayList into a native archive,
# checks JVM parity, provenance, incremental reuse, and ArrayList.get parity.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/phase9
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-phase9

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }
command -v nm >/dev/null || { echo "need nm on PATH"; exit 2; }

JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }
[ -f "$JAVA_HOME/jmods/java.base.jmod" ] || { echo "JDK has no jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }

sb_build

rm -rf "$NATIVE_OUT" "$OUT"
mkdir -p "$OUT/app" "$OUT/get" "$NATIVE_OUT/lib1" "$NATIVE_OUT/lib2" "$NATIVE_OUT/app"

javac --release 17 -d "$OUT/app" "$FIX/src/Main.java"
javac --release 17 -d "$OUT/get" "$FIX/src/GetMain.java"

ADMIT=(
  --admit java/util/ArrayList
  --admit java/util/AbstractList
  --admit java/util/AbstractCollection
  --admit java/util/Arrays
  --admit java/lang/Math
  --admit jdk/internal/util/ArraysSupport
)
ROOTS=(
  --root 'java/util/ArrayList.<init>()V'
  --root 'java/util/ArrayList.<init>(I)V'
  --root 'java/util/ArrayList.add(Ljava/lang/Object;)Z'
  --root 'java/util/ArrayList.size()I'
  --root 'java/util/ArrayList.toArray()[Ljava/lang/Object;'
)

# The runtime is one object for each unit that its manifest lists.
UNITS=$(python3 -c "import json; print(len(json.load(open('runtime/manifest.json'))['units']))")
fail=0

# lib writes the archive next to the working directory.
build_lib() {
  local dir="$1"
  mkdir -p "$dir"
  (
    cd "$dir"
    set +e
    "$OLDPWD/$SPACEBOUND" lib --name arraylist --jdk "$JAVA_HOME" "${ADMIT[@]}" "${ROOTS[@]}" \
      --stats-json lib.json --cache-dir "$dir/cache" \
      >lib.log 2>&1
    echo $? >exit.code
  )
}

build_lib "$NATIVE_OUT/lib1"
code=$(cat "$NATIVE_OUT/lib1/exit.code")
[ "$code" = 0 ] || { echo "FAIL lib1 (exit $code)"; cat "$NATIVE_OUT/lib1/lib.log"; fail=1; }

build_lib "$NATIVE_OUT/lib2"
code=$(cat "$NATIVE_OUT/lib2/exit.code")
[ "$code" = 0 ] || { echo "FAIL lib2 (exit $code)"; cat "$NATIVE_OUT/lib2/lib.log"; fail=1; }

if [ "$fail" = 0 ]; then
  if ! cmp -s "$NATIVE_OUT/lib1/arraylist.sbmeta" "$NATIVE_OUT/lib2/arraylist.sbmeta"; then
    echo "FAIL sbmeta differs across two lib builds"; fail=1
  else
    echo "ok sbmeta (byte-identical)"
  fi
  abi=$(sed -n 's/.*runtimeABIVersion = \([0-9][0-9]*\)/\1/p' Sources/Driver/Toolchain.swift)
  python3 - "$NATIVE_OUT/lib1/arraylist.sbmeta" "$NATIVE_OUT/lib1/lib.json" "$NATIVE_OUT/lib2/lib.json" "$JAVA_HOME" "$abi" <<'PY' || fail=1
import hashlib, json, sys, zipfile, pathlib
meta = json.load(open(sys.argv[1]))
s1 = json.load(open(sys.argv[2]))
s2 = json.load(open(sys.argv[3]))
home = sys.argv[4]
abi = int(sys.argv[5])
assert meta["format"] == 1
assert meta["archive"] == "arraylist.a"
assert meta["runtimeABI"] == abi, (meta["runtimeABI"], abi)
assert meta["target"]
jdk = meta["openjdk"]
assert jdk["javaRuntimeVersion"], jdk
assert jdk["javaHome"]
# The file the classes were read from, which depends on their source.
source = {"jimage": "lib/modules", "jmod": "java.base.jmod"}[jdk["platformSource"]]
assert jdk["jmod"].endswith(source), jdk
names = sorted(c["name"] for c in meta["classes"])
expect = [
    "java/lang/Math",
    "java/util/AbstractCollection",
    "java/util/AbstractList",
    "java/util/ArrayList",
    "java/util/Arrays",
    "jdk/internal/util/ArraysSupport",
]
assert names == expect, names
by_name = {c["name"]: c for c in meta["classes"]}
al = by_name["java/util/ArrayList"]
methods = {(m["name"], m["descriptor"]) for m in al["methods"]}
for name, desc in (
    ("<init>", "()V"),
    ("<init>", "(I)V"),
    ("add", "(Ljava/lang/Object;)Z"),
    ("size", "()I"),
    ("toArray", "()[Ljava/lang/Object;"),
):
    assert (name, desc) in methods, (name, desc, methods)
assert ("get", "(I)Ljava/lang/Object;") not in methods
prov = {c["name"]: c for c in jdk["classes"]}
assert sorted(prov) == expect, sorted(prov)
jmod = pathlib.Path(home) / "jmods" / "java.base.jmod"
raw = jmod.read_bytes()
if raw[4:6] == b"PK":
    raw = raw[4:]
z = zipfile.ZipFile(__import__("io").BytesIO(raw))
data = z.read("classes/java/util/ArrayList.class")
digest = hashlib.sha256(data).hexdigest()
assert prov["java/util/ArrayList"]["sha256"] == digest, prov["java/util/ArrayList"]
assert prov["java/util/ArrayList"]["entry"] == "classes/java/util/ArrayList.class"
assert prov["java/util/ArrayList"]["size"] == len(data)
assert s1["modules_sha256"] == s2["modules_sha256"]
# Classes with compiled bodies: Math/Arrays contribute metadata only because
# every reached call into them is an intrinsic (their bodies are never
# emitted). The archive and provenance sets above still cover all six.
assert s1["jdk_classes_compiled"] == [
    "java/util/AbstractCollection",
    "java/util/AbstractList",
    "java/util/ArrayList",
    "jdk/internal/util/ArraysSupport",
], s1["jdk_classes_compiled"]
roots = set(meta["roots"])
assert "java/util/ArrayList.<init>()V" in roots
assert "java/util/ArrayList.toArray()[Ljava/lang/Object;" in roots
print("ok provenance (%s, %d classes)" % (jdk["javaRuntimeVersion"], len(names)))
print("lib cold seconds %.3f" % s1["seconds"]["total"])
print("lib repeat seconds %.3f" % s2["seconds"]["total"])
PY
  if nm "$NATIVE_OUT/lib1/arraylist.a" | grep -F 'sb_java_sutil_sArrayList_get_' >/dev/null; then
    echo "FAIL archive exports ArrayList.get"; fail=1
  fi
  if nm "$NATIVE_OUT/lib1/arraylist.a" | grep -F 'toString' >/dev/null; then
    echo "FAIL archive pulled toString"; nm "$NATIVE_OUT/lib1/arraylist.a" | grep toString; fail=1
  fi
  if ! nm "$NATIVE_OUT/lib1/arraylist.a" | grep -F 'sb_java_sutil_sArrayList_add_' >/dev/null; then
    echo "FAIL archive missing ArrayList.add"; fail=1
  else
    echo "ok archive symbols (add present, get and toString absent)"
  fi
fi

# 2. JVM parity of the app against the archive.
set +e
java -cp "$OUT/app" Main >"$NATIVE_OUT/jvm.out" 2>"$NATIVE_OUT/jvm.err"
jvm_exit=$?
set -e

set +e
"$SPACEBOUND" build --no-default-jdk -j 1 --cache-dir "$NATIVE_OUT/app/cache" \
  --lib "$NATIVE_OUT/lib1/arraylist.sbmeta" \
  --main-class Main --stats-json "$NATIVE_OUT/app/cold.json" \
  -o "$NATIVE_OUT/app/main9" "$OUT/app" >"$NATIVE_OUT/app/cold.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL app cold (exit $code)"; cat "$NATIVE_OUT/app/cold.log"; fail=1; }

if [ "$fail" = 0 ]; then
  set +e
  "$NATIVE_OUT/app/main9" >"$NATIVE_OUT/app/af.out" 2>"$NATIVE_OUT/app/af.err"
  sb_exit=$?
  set -e
  if ! cmp -s "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/app/af.out"; then
    echo "FAIL stdout differs"; diff -u "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/app/af.out" || true; fail=1
  fi
  if ! cmp -s "$NATIVE_OUT/jvm.err" "$NATIVE_OUT/app/af.err"; then
    echo "FAIL stderr differs"; diff -u "$NATIVE_OUT/jvm.err" "$NATIVE_OUT/app/af.err" || true; fail=1
  fi
  if [ "$jvm_exit" != "$sb_exit" ]; then
    echo "FAIL exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1
  fi
  if [ "$fail" = 0 ]; then echo "ok parity (exit $sb_exit)"; fi
  python3 - "$NATIVE_OUT/app/cold.json" "$UNITS" <<'PY' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
units = int(sys.argv[2])
assert s["jdk_classes_compiled"] == [], s["jdk_classes_compiled"]
assert s["cache"]["misses"] == units + 2, s["cache"]
assert s["clang_invocations"] == units + 3, s["clang_invocations"]
assert s["link_skipped"] is False
print("ok app cold (jdk classes 0, misses %d, clang %d, seconds %.3f)" % (units + 2, units + 3, s["seconds"]["total"]))
PY
fi

# 3. App-only edit reuses the archive; a no-op build skips compile and link.
if [ "$fail" = 0 ]; then
  mtime1=$(stat -f %m "$NATIVE_OUT/lib1/arraylist.a")
  mkdir -p "$NATIVE_OUT/edit-src"
  python3 - "$FIX/src/Main.java" "$NATIVE_OUT/edit-src/Main.java" <<'PY'
import sys
text = open(sys.argv[1]).read()
old = 'System.out.println(list.size());'
new = 'System.out.println(list.size());\n        System.out.println("edited");'
if old not in text:
    raise SystemExit('anchor missing')
open(sys.argv[2], "w").write(text.replace(old, new, 1))
PY
  javac --release 17 -d "$OUT/app" "$NATIVE_OUT/edit-src/Main.java"
  set +e
  "$SPACEBOUND" build --no-default-jdk -j 1 --cache-dir "$NATIVE_OUT/app/cache" \
    --lib "$NATIVE_OUT/lib1/arraylist.sbmeta" \
    --main-class Main --stats-json "$NATIVE_OUT/app/edit.json" \
    -o "$NATIVE_OUT/app/main9" "$OUT/app" >"$NATIVE_OUT/app/edit.log" 2>&1
  code=$?
  set -e
  [ "$code" = 0 ] || { echo "FAIL app edit (exit $code)"; cat "$NATIVE_OUT/app/edit.log"; fail=1; }
  mtime2=$(stat -f %m "$NATIVE_OUT/lib1/arraylist.a")
  [ "$mtime1" = "$mtime2" ] || { echo "FAIL archive was rewritten"; fail=1; }
  python3 - "$NATIVE_OUT/app/edit.json" "$UNITS" <<'PY' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
units = int(sys.argv[2])
assert s["jdk_classes_compiled"] == [], s["jdk_classes_compiled"]
assert s["cache"]["misses"] == 1, s["cache"]
assert s["cache"]["hits"] == units + 1, s["cache"]
assert s["clang_invocations"] == 2, s["clang_invocations"]
assert s["link_skipped"] is False
print("ok app edit (archive reused, misses 1, clang 2)")
PY

  set +e
  "$SPACEBOUND" build --no-default-jdk -j 1 --cache-dir "$NATIVE_OUT/app/cache" \
    --lib "$NATIVE_OUT/lib1/arraylist.sbmeta" \
    --main-class Main --stats-json "$NATIVE_OUT/app/warm.json" \
    -o "$NATIVE_OUT/app/main9" "$OUT/app" >"$NATIVE_OUT/app/warm.log" 2>&1
  code=$?
  set -e
  [ "$code" = 0 ] || { echo "FAIL app warm (exit $code)"; cat "$NATIVE_OUT/app/warm.log"; fail=1; }
  python3 - "$NATIVE_OUT/app/warm.json" "$UNITS" <<'PY' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
units = int(sys.argv[2])
assert s["jdk_classes_compiled"] == [], s["jdk_classes_compiled"]
assert s["cache"]["hits"] == units + 2, s["cache"]
assert s["cache"]["misses"] == 0, s["cache"]
assert s["clang_invocations"] == 0, s["clang_invocations"]
assert s["link_skipped"] is True
print("ok app warm (clang 0, link skipped, seconds %.3f)" % s["seconds"]["total"])
PY
fi

# 4. get() links. GetMain and GetParity match the JVM.
# The add/size/toArray archive above still must not export get.
if [ "$fail" = 0 ]; then
  mkdir -p "$OUT/parity" "$NATIVE_OUT/getlib"
  javac --release 17 -d "$OUT/parity" fixtures/jdk/GetParity.java
  # Some admitted names exist only on newer JDKs (Formatter$FormatSpecifierParser
  # and DecimalDigits appear on 26+). Filter the list against the running jmod
  # so one script gates JDK 21 and newer runtimes. Filtered names are reported;
  # a filtered-but-needed class still fails loudly later as "no implementation".
  ADMIT_LIST=$(cat << 'EOF'
java/io/IOException
java/io/ObjectStreamField
java/lang/Appendable
java/lang/Character
java/lang/CharacterData
java/lang/CharacterData00
java/lang/CharacterData01
java/lang/CharacterData02
java/lang/CharacterData03
java/lang/CharacterData0E
java/lang/CharacterDataLatin1
java/lang/CharacterDataPrivateUse
java/lang/CharacterDataUndefined
java/lang/Comparable
java/lang/Double
java/lang/Enum
java/lang/Exception
java/lang/IllegalArgumentException
java/lang/IndexOutOfBoundsException
java/lang/Integer
java/lang/Integer$IntegerCache
java/lang/Math
java/lang/Number
java/lang/NumberFormatException
java/lang/Record
java/lang/RuntimeException
java/lang/String
java/lang/String$CaseInsensitiveComparator
java/lang/StringLatin1
java/lang/StringUTF16
java/lang/StackTraceElement
java/util/AbstractCollection
java/util/AbstractList
java/util/AbstractList$Itr
java/util/AbstractList$ListItr
java/util/ArrayList$Itr
java/util/ArrayList$ListItr
java/util/AbstractList$Itr
java/util/AbstractMap
java/util/AbstractSet
java/util/ArrayList
java/util/ArrayList$Itr
java/util/Arrays
java/util/Collection
java/util/Collections
java/util/Collections$EmptySet
java/util/Collections$EmptyList
java/util/Collections$EmptyMap
java/util/Collections$EmptyIterator
java/util/Collections$EmptyListIterator
java/util/ConcurrentModificationException
java/util/DuplicateFormatFlagsException
java/util/FormatFlagsConversionMismatchException
java/util/Formattable
java/util/Formatter
java/util/Formatter$Conversion
java/util/Formatter$DateTime
java/util/Formatter$FixedString
java/util/Formatter$Flags
java/util/Formatter$FormatSpecifier
java/util/Formatter$FormatSpecifierParser
java/util/Formatter$FormatString
java/util/FormatterClosedException
java/util/IllegalFormatArgumentIndexException
java/util/IllegalFormatException
java/util/IllegalFormatFlagsException
java/util/IllegalFormatPrecisionException
java/util/IllegalFormatWidthException
java/util/ImmutableCollections
java/util/ImmutableCollections$AbstractImmutableCollection
java/util/ImmutableCollections$AbstractImmutableList
java/util/ImmutableCollections$AbstractImmutableMap
java/util/ImmutableCollections$AbstractImmutableSet
java/util/ImmutableCollections$List12
java/util/ImmutableCollections$ListItr
java/util/ImmutableCollections$ListN
java/util/ImmutableCollections$MapN
java/util/ImmutableCollections$MapN$1
java/util/ImmutableCollections$MapN$MapNIterator
java/util/ImmutableCollections$SetN
java/util/ImmutableCollections$SetN$SetNIterator
java/util/Iterator
java/util/KeyValueHolder
java/util/List
java/util/ListIterator
java/util/Locale
java/util/Locale$Category
java/util/Map
java/util/Map$Entry
java/util/MissingFormatArgumentException
java/util/MissingFormatWidthException
java/util/NoSuchElementException
java/util/Objects
java/util/SequencedCollection
java/util/Set
java/util/StringJoiner
java/util/UnknownFormatConversionException
java/util/UnknownFormatFlagsException
java/util/function/BiFunction
jdk/internal/access/JavaLangAccess
jdk/internal/access/SharedSecrets
jdk/internal/util/ArraysSupport
jdk/internal/util/DecimalDigits
jdk/internal/util/Preconditions
sun/util/locale/BaseLocale
sun/util/locale/LocaleExtensions
EOF
)
  PRESENT=$(python3 - "$JAVA_HOME" "$ADMIT_LIST" <<'PY'
import io, sys, zipfile
raw = open(sys.argv[1] + "/jmods/java.base.jmod", "rb").read()
if raw[4:6] == b"PK":
    raw = raw[4:]
names = set(zipfile.ZipFile(io.BytesIO(raw)).namelist())
missing = []
for n in sys.argv[2].split():
    if "classes/" + n + ".class" in names:
        print(n)
    else:
        missing.append(n)
if missing:
    sys.stderr.write("phase9: admits absent from this JDK: %s\n" % " ".join(missing))
PY
)
  GET_ADMIT=()
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    GET_ADMIT+=(--admit "$name")
  done <<< "$PRESENT"
  set +e
  (
    cd "$NATIVE_OUT/getlib"
    "$OLDPWD/$SPACEBOUND" lib --name arraylist-get --jdk "$JAVA_HOME" "${GET_ADMIT[@]}" \
      --root 'java/util/ArrayList.get(I)Ljava/lang/Object;' \
      --root 'java/util/ArrayList.<init>()V' \
      --root 'java/util/ArrayList.add(Ljava/lang/Object;)Z' \
      --root 'java/util/AbstractCollection.contains(Ljava/lang/Object;)Z' \
      --root 'java/util/AbstractCollection.containsAll(Ljava/util/Collection;)Z' \
      --root 'java/util/AbstractCollection.isEmpty()Z' \
      --root 'java/util/AbstractCollection.toString()Ljava/lang/String;' \
      --root 'java/util/AbstractList.equals(Ljava/lang/Object;)Z' \
      --root 'java/util/AbstractList.hashCode()I' \
      --root 'java/util/AbstractList.iterator()Ljava/util/Iterator;' \
      --root 'java/util/AbstractList.listIterator()Ljava/util/ListIterator;' \
      --root 'java/util/AbstractList.listIterator(I)Ljava/util/ListIterator;' \
      >get-lib.log 2>&1
    echo $? >get-lib.exit
  )
  set -e
  code=$(cat "$NATIVE_OUT/getlib/get-lib.exit")
  [ "$code" = 0 ] || { echo "FAIL get-root (exit $code)"; cat "$NATIVE_OUT/getlib/get-lib.log"; fail=1; }
  if [ "$fail" = 0 ]; then
    if ! nm "$NATIVE_OUT/getlib/arraylist-get.a" | grep -F 'sb_java_sutil_sArrayList_get_' >/dev/null; then
      echo "FAIL get archive missing ArrayList.get"; fail=1
    else
      echo "ok get archive exports ArrayList.get"
    fi
  fi

  parity_app() { # name main-class classes-dir
    local name=$1 main=$2 cp=$3
    set +e
    java -cp "$cp" "$main" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
    local jvm_exit=$?
    "$SPACEBOUND" build --no-default-jdk --lib "$NATIVE_OUT/getlib/arraylist-get.sbmeta" \
      --jdk "$JAVA_HOME" "${GET_ADMIT[@]}" \
      --main-class "$main" -o "$NATIVE_OUT/$name" "$cp" \
      >"$NATIVE_OUT/$name.build.log" 2>&1
    local code=$?
    set -e
    [ "$code" = 0 ] || { echo "FAIL $name build (exit $code)"; cat "$NATIVE_OUT/$name.build.log"; fail=1; return; }
    set +e
    "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
    local sb_exit=$?
    set -e
    if ! cmp -s "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out"; then
      echo "FAIL $name stdout"; diff -u "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" || true; fail=1
    fi
    if ! cmp -s "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err"; then
      echo "FAIL $name stderr"; diff -u "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err" || true; fail=1
    fi
    if [ "$jvm_exit" != "$sb_exit" ]; then
      echo "FAIL $name exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1
    fi
    if [ "$fail" = 0 ]; then echo "ok $name parity (exit $sb_exit)"; fi
  }

  if [ "$fail" = 0 ]; then
    parity_app getmain GetMain "$OUT/get"
    parity_app getparity GetParity "$OUT/parity"
  fi
fi

# 5. Default-admit applications match the JVM. ArrayListOnly and HashMapOnly
# use only the default JDK slice (no --admit/--root): this is the expansion
# gate for collections in the default build.
if [ "$fail" = 0 ]; then
  mkdir -p "$OUT/admit"
  javac --release 17 -d "$OUT/admit" fixtures/jdk/ArrayListOnly.java fixtures/jdk/HashMapOnly.java
  parity_default_admit() { # name main-class
    local name=$1 main=$2
    set +e
    java -cp "$OUT/admit" "$main" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
    local jvm_exit=$?
    "$SPACEBOUND" build --jdk "$JAVA_HOME" --main-class "$main" \
      -o "$NATIVE_OUT/$name" "$OUT/admit" >"$NATIVE_OUT/$name.build.log" 2>&1
    local code=$?
    set -e
    [ "$code" = 0 ] || { echo "FAIL $name build (exit $code)"; cat "$NATIVE_OUT/$name.build.log"; fail=1; return; }
    set +e
    "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
    local sb_exit=$?
    set -e
    if ! cmp -s "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out"; then
      echo "FAIL $name stdout"; diff -u "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" || true; fail=1
    fi
    if ! cmp -s "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err"; then
      echo "FAIL $name stderr"; diff -u "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err" || true; fail=1
    fi
    if [ "$jvm_exit" != "$sb_exit" ]; then
      echo "FAIL $name exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1
    fi
    if [ "$fail" = 0 ]; then echo "ok $name default-admit parity (exit $sb_exit)"; fi
  }
  parity_default_admit arraylist-only ArrayListOnly
  parity_default_admit hashmap-only HashMapOnly
fi

# 6. Explicit-admit applications match the JVM. StringJoiner needs only its
# own admit; ArrayDeque additionally needs its iterator admitted (inner
# classes are never pulled in implicitly).
if [ "$fail" = 0 ]; then
  mkdir -p "$OUT/explicit"
  javac --release 17 -d "$OUT/explicit" fixtures/jdk/StringJoinerOnly.java fixtures/jdk/ArrayDequeOnly.java
  parity_explicit_admit() { # name main-class admit...
    local name=$1 main=$2
    shift 2
    set +e
    java -cp "$OUT/explicit" "$main" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
    local jvm_exit=$?
    "$SPACEBOUND" build --jdk "$JAVA_HOME" "$@" --main-class "$main" \
      -o "$NATIVE_OUT/$name" "$OUT/explicit" >"$NATIVE_OUT/$name.build.log" 2>&1
    local code=$?
    set -e
    [ "$code" = 0 ] || { echo "FAIL $name build (exit $code)"; cat "$NATIVE_OUT/$name.build.log"; fail=1; return; }
    set +e
    "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
    local sb_exit=$?
    set -e
    if ! cmp -s "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out"; then
      echo "FAIL $name stdout"; diff -u "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" || true; fail=1
    fi
    if ! cmp -s "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err"; then
      echo "FAIL $name stderr"; diff -u "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err" || true; fail=1
    fi
    if [ "$jvm_exit" != "$sb_exit" ]; then
      echo "FAIL $name exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1
    fi
    if [ "$fail" = 0 ]; then echo "ok $name explicit-admit parity (exit $sb_exit)"; fi
  }
  parity_explicit_admit stringjoiner-only StringJoinerOnly --admit java/util/StringJoiner
  parity_explicit_admit arraydeque-only ArrayDequeOnly --admit java/util/ArrayDeque \
    --admit 'java/util/ArrayDeque$DeqIterator'
fi

if [ "$fail" != 0 ]; then
  echo "PHASE 9 FAILED"
  exit 1
fi
echo "PHASE 9 PASSED"
