#!/usr/bin/env bash
# Phase-4 dependency-pack gate: builds a shared-library pack from project A,
# reuses it from project B, reuses it across process/build caches (module
# index enabled with --lib), checks shadowing vs plain --lib duplicate errors,
# builds a JDK .sbmeta pack for --no-default-jdk, and probes/precompiles the
# Spring reflection framework used by fixtures/spring/framework.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/pack
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-packs

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }
[ -f "$JAVA_HOME/jmods/java.base.jmod" ] || { echo "JDK has no jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }

sb_build
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT/shared" "$OUT/a" "$OUT/b" "$OUT/jdk" "$NATIVE_OUT"

javac --release 17 -d "$OUT/shared" "$FIX"/shared/shared/*.java
cp "$FIX/shared/shared/pricing.txt" "$OUT/shared/shared/pricing.txt"
javac --release 17 -cp "$OUT/shared" -d "$OUT/a" "$FIX"/project-a/a/*.java
javac --release 17 -cp "$OUT/shared" -d "$OUT/b" "$FIX"/project-b/b/*.java
javac --release 17 -d "$OUT/jdk" "$FIX"/jdk/*.java

java -cp "$OUT/shared:$OUT/a" a.Main >"$NATIVE_OUT/a.jvm"
java -cp "$OUT/shared:$OUT/b" b.Main >"$NATIVE_OUT/b.jvm"
java -cp "$OUT/shared:$OUT/b" b.ResourceMain >"$NATIVE_OUT/b-resource.jvm"
java -cp "$OUT/jdk" Main >"$NATIVE_OUT/jdk.jvm"

fail=0
same() { # label expected actual
  if cmp -s "$2" "$3"; then echo "ok $1"; else echo "FAIL $1: differs"; diff -u "$2" "$3" || true; fail=1; fi
}

CACHE=$NATIVE_OUT/pack-cache
set +e
"$SPACEBOUND" pack create --name pricing --cache-dir "$CACHE" \
  --from-project "$OUT/a" --main-class a.Main --jdk "$JAVA_HOME" \
  --stats-json "$NATIVE_OUT/create-a.json" "$OUT/shared" \
  >"$NATIVE_OUT/create-a.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL pack create A (exit $code)"; tail -60 "$NATIVE_OUT/create-a.log"; fail=1; }

if [ "$fail" = 0 ]; then
  "$SPACEBOUND" pack list --cache-dir "$CACHE" --json >"$NATIVE_OUT/list.json"
  "$SPACEBOUND" pack show pricing --cache-dir "$CACHE" --json >"$NATIVE_OUT/show.json"
  PACK_PATH=$("$SPACEBOUND" pack path pricing --cache-dir "$CACHE")
  python3 - "$NATIVE_OUT/create-a.json" "$NATIVE_OUT/list.json" "$NATIVE_OUT/show.json" "$PACK_PATH" <<'PY' || fail=1
import json, os, pathlib, sys
out = json.load(open(sys.argv[1]))
lst = json.load(open(sys.argv[2]))
show = json.load(open(sys.argv[3]))
path = sys.argv[4]
assert out["name"] == "pricing" and out["reused"] is False, out
assert out["classes"] > 0 and out["libraries"] == 1, out
assert path == out["path"] and pathlib.Path(path, "pack.json").exists(), (path, out)
assert len(lst) == 1 and lst[0]["name"] == "pricing" and lst[0]["key"] == out["key"], lst
assert show["name"] == "pricing" and show["key"] == out["key"], show
assert show["libraries"][0]["path"] == "libs/pricing.sbmeta", show["libraries"]
assert len(show["inputs"]) == 2 and {i["role"] for i in show["inputs"]} == {"dependency", "project"}, show["inputs"]
assert show["options"]["roots"] == [] and show["rootCount"] > 0, show["rootCount"]
assert show["resources"]["entries"] >= 1 and pathlib.Path(path, show["resources"]["path"]).exists(), show["resources"]
print("ok pack create metadata (%d classes, %d roots, %d resources)" % (
    out["classes"], show["rootCount"], show["resources"]["entries"]))
PY
  # Same project/dependencies again: the content-addressed cache reuses it.
  "$SPACEBOUND" pack create --name pricing --cache-dir "$CACHE" \
    --from-project "$OUT/a" --main-class a.Main --jdk "$JAVA_HOME" \
    --stats-json "$NATIVE_OUT/create-b.json" "$OUT/shared" \
    >"$NATIVE_OUT/create-b.log" 2>&1
  python3 - "$NATIVE_OUT/create-b.json" "$PACK_PATH" <<'PY' || fail=1
import json, sys
out = json.load(open(sys.argv[1]))
assert out["reused"] is True and out["path"] == sys.argv[2], out
print("ok pack cache reuse (seconds %.3f)" % out["seconds"])
PY
  grep -q "reused dependency pack pricing" "$NATIVE_OUT/create-b.log" || { echo "FAIL pack reuse message"; fail=1; }

  # Project B has a fresh build cache and only its own classes as input; the
  # pack supplies the shared dependency and the JDK classes it needs.
  B_CACHE=$NATIVE_OUT/b-cache
  "$SPACEBOUND" build --no-default-jdk --pack "$PACK_PATH" --cache-dir "$B_CACHE" \
    --main-class b.Main --stats-json "$NATIVE_OUT/build-b.json" \
    -o "$OUT/mainb" "$OUT/b" >"$NATIVE_OUT/build-b.log" 2>&1
  "$OUT/mainb" >"$NATIVE_OUT/b.out"
  same "cross-project pack build output" "$NATIVE_OUT/b.jvm" "$NATIVE_OUT/b.out"
  python3 - "$NATIVE_OUT/build-b.json" <<'PY' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
assert s["linked"] is True and s["diagnostics"] == 0, s
assert s["libs"] and len(s["packs"]) == 1, (s["libs"], s["packs"])
assert s["jdk_classes_compiled"] == [], s["jdk_classes_compiled"]
print("ok cross-project pack build (modules %d, objects %d, seconds %.3f)" % (
    s["modules_regenerated"], s["objects_compiled"], s["seconds"]["total"]))
PY
  # A different output path with the same cache reuses app modules through the
  # module index even though libraries are linked.
  "$SPACEBOUND" build --no-default-jdk --pack "$PACK_PATH" --cache-dir "$B_CACHE" \
    --main-class b.Main --stats-json "$NATIVE_OUT/build-b2.json" \
    -o "$OUT/mainb2" "$OUT/b" >"$NATIVE_OUT/build-b2.log" 2>&1
  "$OUT/mainb2" >"$NATIVE_OUT/b2.out"
  same "project B relink output" "$NATIVE_OUT/b.jvm" "$NATIVE_OUT/b2.out"
  python3 - "$NATIVE_OUT/build-b2.json" <<'PY' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
assert s["modules_regenerated"] == 0 and s["modules_reused"] > 0, s
assert s["cache_layers"]["module_index"]["hits"] == s["modules_reused"], s["cache_layers"]
assert s["objects_compiled"] == 0 and s["linked"] is True, s
print("ok module index with pack (%d modules reused)" % s["modules_reused"])
PY
  # Project B reads a resource from the dependency without being given the
  # dependency directory or jar; it comes from the pack's resources.zip.
  "$SPACEBOUND" build --pack "$PACK_PATH" --cache-dir "$NATIVE_OUT/b-resource-cache" \
    --main-class b.ResourceMain --stats-json "$NATIVE_OUT/build-b-resource.json" \
    -o "$OUT/mainbr" "$OUT/b" >"$NATIVE_OUT/build-b-resource.log" 2>&1 || {
    echo "FAIL pack resource build"; tail -60 "$NATIVE_OUT/build-b-resource.log"; fail=1; }
  if [ "$fail" = 0 ]; then
    "$OUT/mainbr" >"$NATIVE_OUT/br.out"
    same "pack resource read" "$NATIVE_OUT/b-resource.jvm" "$NATIVE_OUT/br.out"
  fi

  # Passing the original dependency directory for its resources is allowed
  # with --pack (the pack shadows its classes), but plain --lib still rejects it.
  "$SPACEBOUND" build --no-default-jdk --pack "$PACK_PATH" --cache-dir "$NATIVE_OUT/b-shadow-cache" \
    --main-class b.Main -o "$OUT/mainbs" "$OUT/b" "$OUT/shared" \
    >"$NATIVE_OUT/build-shadow.log" 2>&1
  "$OUT/mainbs" >"$NATIVE_OUT/bs.out"
  same "pack shadowing input" "$NATIVE_OUT/b.jvm" "$NATIVE_OUT/bs.out"
  if "$SPACEBOUND" build --no-default-jdk --lib "$PACK_PATH/libs/pricing.sbmeta" \
    --cache-dir "$NATIVE_OUT/b-dup-cache" --main-class b.Main -o "$OUT/maindup" \
    "$OUT/b" "$OUT/shared" >"$NATIVE_OUT/build-dup.log" 2>&1; then
    echo "FAIL plain --lib accepted duplicate input class"; fail=1
  elif grep -Eq "shared[./]Pricing" "$NATIVE_OUT/build-dup.log"; then
    echo "ok plain --lib duplicate rejection"
  else
    echo "FAIL plain --lib duplicate message"; cat "$NATIVE_OUT/build-dup.log"; fail=1
  fi
fi

# JDK pack workflow: precompile an ArrayList slice with explicit admits/roots.
JDK_CACHE=$NATIVE_OUT/jdk-cache
ADMITS=(--admit java/util/ArrayList --admit java/util/AbstractList
  --admit java/util/AbstractCollection --admit java/util/Arrays
  --admit java/lang/Math --admit jdk/internal/util/ArraysSupport)
ROOTS=(
  --root 'java/util/ArrayList.<init>()V'
  --root 'java/util/ArrayList.<init>(I)V'
  --root 'java/util/ArrayList.add(Ljava/lang/Object;)Z'
  --root 'java/util/ArrayList.size()I'
  --root 'java/util/ArrayList.get(I)Ljava/lang/Object;'
  --root 'java/util/ArrayList.toArray()[Ljava/lang/Object;'
)
set +e
"$SPACEBOUND" pack create --name jdk-collections --cache-dir "$JDK_CACHE" \
  --jdk "$JAVA_HOME" --no-default-jdk "${ADMITS[@]}" "${ROOTS[@]}" \
  --stats-json "$NATIVE_OUT/jdk-pack.json" >"$NATIVE_OUT/jdk-create.log" 2>&1
code=$?
set -e
if [ "$code" != 0 ]; then
  echo "FAIL JDK pack create (exit $code)"; tail -60 "$NATIVE_OUT/jdk-create.log"; fail=1
else
  JDK_PACK=$("$SPACEBOUND" pack path jdk-collections --cache-dir "$JDK_CACHE")
  "$SPACEBOUND" build --no-default-jdk --pack "$JDK_PACK" \
    --cache-dir "$NATIVE_OUT/jdk-build-cache" --main-class Main \
    --stats-json "$NATIVE_OUT/jdk-build.json" -o "$OUT/mainjdk" "$OUT/jdk" \
    >"$NATIVE_OUT/jdk-build.log" 2>&1 || { echo "FAIL JDK pack build"; tail -60 "$NATIVE_OUT/jdk-build.log"; fail=1; }
  if [ "$fail" = 0 ]; then
    "$OUT/mainjdk" >"$NATIVE_OUT/jdk.out"
    same "JDK pack build output" "$NATIVE_OUT/jdk.jvm" "$NATIVE_OUT/jdk.out"
    python3 - "$NATIVE_OUT/jdk-pack.json" "$NATIVE_OUT/jdk-build.json" <<'PY' || fail=1
import json, sys
pack = json.load(open(sys.argv[1])); build = json.load(open(sys.argv[2]))
assert pack["reused"] is False and pack["classes"] > 0, pack
assert build["linked"] is True and build["jdk_classes_compiled"] == [], build
print("ok JDK .sbmeta pack (%d classes)" % pack["classes"])
PY
  fi
fi

# Spring reflection workflow on fixtures/spring/framework (Wire framework).
SW=$NATIVE_OUT/spring
mkdir -p "$SW/app" "$SW/lib" "$SW/classes" "$SW/cache"
javac --release 17 -d "$SW/classes" "$FIX/../spring/framework/lib/wire/Wire.java"
jar cf "$SW/lib.jar" -C "$SW/classes" .
javac --release 17 -cp "$SW/lib.jar" -d "$SW/app" "$FIX/../spring/framework/app/shop/App.java"
java -cp "$SW/app:$SW/lib.jar" shop.App >"$SW/jvm.out"
set +e
"$SPACEBOUND" pack create --name wire --cache-dir "$SW/cache" \
  --from-project "$SW/app" --main-class shop.App --reflection=app \
  --missing-classes=runtime --jdk "$JAVA_HOME" \
  --stats-json "$SW/pack.json" "$SW/lib.jar" >"$SW/create.log" 2>&1
code=$?
set -e
if [ "$code" != 0 ]; then
  echo "FAIL Spring reflection pack create (exit $code)"; tail -60 "$SW/create.log"; fail=1
else
  WIRE_PACK=$("$SPACEBOUND" pack path wire --cache-dir "$SW/cache")
  "$SPACEBOUND" build --no-default-jdk --reflection=app --missing-classes=runtime \
    --pack "$WIRE_PACK" --cache-dir "$SW/build-cache" --main-class shop.App \
    --stats-json "$SW/build.json" -o "$SW/app-native" "$SW/app" >"$SW/build.log" 2>&1 || {
      echo "FAIL Spring reflection pack build"; tail -60 "$SW/build.log"; fail=1; }
  if [ "$fail" = 0 ]; then
    "$SW/app-native" >"$SW/out"
    same "Spring reflection pack output" "$SW/jvm.out" "$SW/out"
    python3 - "$SW/pack.json" "$SW/build.json" <<'PY' || fail=1
import json, sys
pack = json.load(open(sys.argv[1])); build = json.load(open(sys.argv[2]))
assert pack["classes"] > 0 and pack["reused"] is False, pack
assert build["linked"] and build["jdk_classes_compiled"] == [], build
print("ok Spring reflection pack (%d classes)" % pack["classes"])
PY
  fi
fi

# A pack is compiled before the application that uses it, so a method the
# library calls must still dispatch to an override in that application.
OV=$NATIVE_OUT/override
rm -rf "$OV"
mkdir -p "$OV/dep-src/lib" "$OV/app-src/app" "$OV/dep" "$OV/app"
cat >"$OV/dep-src/lib/Base.java" <<'JAVA'
package lib;
public class Base {
    public String hook() { return "base"; }
    public String call() { return hook(); }
    // Only the library calls what the application implements here.
    public interface Task { String go(); }
    public static String run(Task task) { return task.go(); }
}
JAVA
cat >"$OV/app-src/app/Sub.java" <<'JAVA'
package app;
public class Sub extends lib.Base {
    @Override public String hook() { return "override"; }
}
JAVA
cat >"$OV/app-src/app/Main.java" <<'JAVA'
package app;
public class Main {
    static class Callback implements lib.Base.Task {
        public String go() { return "callback"; }
    }
    public static void main(String[] args) {
        if (args.length > 9) return;
        System.out.println(lib.Base.run(new Callback()));
        System.out.println(new Sub().call());
        System.out.println(new lib.Base().call());
    }
}
JAVA
javac --release 17 -d "$OV/dep" "$OV/dep-src/lib/Base.java"
javac --release 17 -cp "$OV/dep" -d "$OV/app" "$OV/app-src/app/Sub.java" "$OV/app-src/app/Main.java"
java -cp "$OV/dep:$OV/app" app.Main >"$OV/jvm.out"
override_run() { # label binary
  local label=$1 binary=$2 code=0
  "$binary" >"$OV/run.out" 2>"$OV/run.err" || code=$?
  if [ "$code" = 0 ]; then
    same "$label" "$OV/jvm.out" "$OV/run.out"
  else
    echo "FAIL $label (exit $code)"; head -5 "$OV/run.out" "$OV/run.err"; fail=1
  fi
}
if "$SPACEBOUND" build --main-class app.Main --cache-dir "$OV/plain-cache" \
  -o "$OV/plain" "$OV/app" "$OV/dep" >"$OV/plain.log" 2>&1; then
  override_run "pack override plain build" "$OV/plain"
else
  code=$?
  echo "FAIL pack override plain build (exit $code)"; tail -20 "$OV/plain.log"; fail=1
fi
SPACEBOUND_ABS=$(cd "$(dirname "$SPACEBOUND")" && pwd)/$(basename "$SPACEBOUND")
# `lib` writes to the current directory.
if (cd "$OV" && "$SPACEBOUND_ABS" lib --name override-lib --cache-dir "$OV/lib-cache" dep) >"$OV/lib.log" 2>&1 \
  && "$SPACEBOUND" build --lib "$OV/override-lib.sbmeta" --main-class app.Main \
    --cache-dir "$OV/lib-build-cache" -o "$OV/linked" "$OV/app" >>"$OV/lib.log" 2>&1; then
  override_run "pack override through lib" "$OV/linked"
else
  code=$?
  echo "FAIL pack override lib build (exit $code)"; tail -20 "$OV/lib.log"; fail=1
fi
if "$SPACEBOUND" pack create --name override --cache-dir "$OV/pack-cache" \
  --from-project "$OV/app" --main-class app.Main --jdk "$JAVA_HOME" \
  "$OV/dep" >"$OV/pack.log" 2>&1; then
  OV_PACK=$("$SPACEBOUND" pack path override --cache-dir "$OV/pack-cache")
  if "$SPACEBOUND" build --pack "$OV_PACK" --main-class app.Main \
    --cache-dir "$OV/build-cache" -o "$OV/packed" "$OV/app" >"$OV/build.log" 2>&1; then
    override_run "pack override through pack" "$OV/packed"
  else
    code=$?
    echo "FAIL pack override pack build (exit $code)"; tail -20 "$OV/build.log"; fail=1
  fi
else
  code=$?
  echo "FAIL pack override pack create (exit $code)"; tail -20 "$OV/pack.log"; fail=1
fi

# Inspection and clean commands.
"$SPACEBOUND" pack clean --cache-dir "$CACHE" --dry-run >"$NATIVE_OUT/clean.log"
grep -q "would remove 1 dependency pack" "$NATIVE_OUT/clean.log" || { echo "FAIL pack clean dry-run"; cat "$NATIVE_OUT/clean.log"; fail=1; }
"$SPACEBOUND" pack clean --cache-dir "$CACHE" >"$NATIVE_OUT/clean.log"
[ ! -d "$CACHE/packs" ] || { echo "FAIL pack clean left packs"; fail=1; }

if [ "$fail" != 0 ]; then
  echo "PHASE 4 PACKS FAILED"
  exit 1
fi
echo "PHASE 4 PACKS PASSED"
