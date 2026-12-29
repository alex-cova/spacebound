#!/usr/bin/env bash
# Java libraries in a Swift app (needs javac, java and swift on PATH).
# `spacebound swift` makes three packages of fixtures/swift/src, and the two
# programs in fixtures/swift/app call them. They print what Check.java and
# CheckObjects.java print on the JVM, then call from many threads, also while
# the collector runs all the time.
# Also checks the header in C and C++, what the command refuses, and the
# example in examples/swift.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/swift
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-swift

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT" "$NATIVE_OUT"
javac -parameters -d "$OUT" "$FIX"/src/*.java "$FIX"/src/*/*.java
case $SPACEBOUND in /*) ;; *) SPACEBOUND=$PWD/$SPACEBOUND ;; esac
CLASSES=$PWD/$OUT

fail=0
ok() { echo "ok $1"; }
bad() { echo "FAIL $1"; fail=1; }

library() { # name export...
  local name=$1 exports=() e
  shift
  for e in "$@"; do exports+=(--export "$e"); done
  "$SPACEBOUND" swift --name "$name" -o "$NATIVE_OUT/$name" --jdk "$JAVA_HOME" "${exports[@]}" "$CLASSES" \
    >"$NATIVE_OUT/$name.log" 2>&1
}
if library Demo demo.Numbers demo.Texts other.Texts demo.Bytes demo.Failures demo.Broken demo.Work; then
  ok "library"
else
  bad "library"; tail -5 "$NATIVE_OUT/Demo.log"; exit 1
fi
SHAPES="shapes.Shape shapes.Square shapes.Circle shapes.BadSize shapes.Range shapes.Words shapes.Values shapes.AnyKind"
library ShapeKit $SHAPES || { bad "library with objects"; tail -5 "$NATIVE_OUT/ShapeKit.log"; exit 1; }
# What Swift can't have is named, and doesn't stop the build.
echo "spacebound: not exported: shapes.Shape.area: Swift has something else with this name" >"$NATIVE_OUT/skipped"
if cmp -s "$NATIVE_OUT/skipped" "$NATIVE_OUT/ShapeKit.log" && [ ! -s "$NATIVE_OUT/Demo.log" ]; then ok "skipped members"; else
  bad "skipped members"; cat "$NATIVE_OUT/ShapeKit.log" "$NATIVE_OUT/Demo.log"
fi
library Second demo.Numbers.count "demo.Numbers.counted()I" || { bad "second library"; cat "$NATIVE_OUT/Second.log"; }

# Names come from the class files: here of `javac -parameters`, in the example
# of `javac -g`.
if grep -qF 'public static func `init`(_ `in`: String?) throws -> String! {' "$NATIVE_OUT/Demo/Sources/Demo/Demo.swift"; then
  ok "names"
else
  bad "names"
fi

for name in Demo ShapeKit; do
  header=$(find "$NATIVE_OUT/$name" -name "C$name.h")
  if clang -x c -std=c11 -Wall -Wextra -Werror -pedantic -fsyntax-only "$header" &&
    clang -x c++ -std=c++17 -Wall -Wextra -Werror -pedantic -fsyntax-only "$header"; then ok "header $name"; else bad "header $name"; fi
done

# A build with nothing to do leaves the files alone, and one that lacks a file
# makes it again.
touch "$NATIVE_OUT/before"
library Demo demo.Numbers demo.Texts other.Texts demo.Bytes demo.Failures demo.Broken demo.Work
if [ -z "$(find "$NATIVE_OUT/Demo" -type f -newer "$NATIVE_OUT/before")" ]; then ok "nothing to do"; else bad "nothing to do"; fi
rm "$NATIVE_OUT/Second/Sources/Second/Second.swift"
library Second demo.Numbers.count "demo.Numbers.counted()I"
if [ -s "$NATIVE_OUT/Second/Sources/Second/Second.swift" ]; then ok "a missing file"; else bad "a missing file"; fi

refuses() { # text name export...
  local text=$1 code=0
  shift
  library "$@" || code=$?
  if [ "$code" = 1 ] && grep -qF "$text" "$NATIVE_OUT/$1.log"; then ok "refuses: $text"; else
    bad "refuses: $text (exit $code)"; tail -3 "$NATIVE_OUT/$1.log"
  fi
}
refuses "demo.Numbers.hidden() is not public" Refused demo.Numbers.hidden
refuses "the inputs and the JDK have no such class or method" Refused demo.Nothing.at
mkdir -p "$NATIVE_OUT/Taken"
echo mine >"$NATIVE_OUT/Taken/notes.txt"
refuses "is not a package of" Taken demo.Numbers
[ "$(ls "$NATIVE_OUT/Taken")" = notes.txt ] || bad "touched a directory that is not its own"

java -cp "$OUT" Check >"$NATIVE_OUT/App.jvm.out"
java -cp "$OUT" CheckObjects >"$NATIVE_OUT/Objects.jvm.out"
cp -R "$FIX/app" "$NATIVE_OUT/app"
if swift build --package-path "$NATIVE_OUT/app" >"$NATIVE_OUT/app.log" 2>&1; then
  ok "app"
else
  bad "app"; grep -E "error|ld:" "$NATIVE_OUT/app.log" | head -20; exit 1
fi
if grep -E "(Demo|ShapeKit)\.(swift|h):.*warning:" "$NATIVE_OUT/app.log"; then bad "warnings"; else ok "no warnings"; fi
bin=$(swift build --package-path "$NATIVE_OUT/app" --show-bin-path)

run() { # program label env...
  local program=$1 label="$1 $2" code=0
  shift 2
  env "$@" "$bin/$program" >"$NATIVE_OUT/$program.sb.out" 2>"$NATIVE_OUT/$program.err" || code=$?
  if [ "$code" != 0 ]; then
    bad "$label: exit $code"; tail -5 "$NATIVE_OUT/$program.sb.out" "$NATIVE_OUT/$program.err"
  elif ! cmp -s "$NATIVE_OUT/$program.jvm.out" "$NATIVE_OUT/$program.sb.out"; then
    bad "$label: output differs"; diff -a "$NATIVE_OUT/$program.jvm.out" "$NATIVE_OUT/$program.sb.out" | head -10 || true
  else
    ok "$label"
  fi
}
run App "stress=97" SPACEBOUND_GC_STRESS=97 ROUNDS=10
run App "stress=1000" SPACEBOUND_GC_STRESS=1000 ROUNDS=20
run App "calls and threads" ROUNDS=200
run Objects "stress=97" SPACEBOUND_GC_STRESS=97 ROUNDS=10
run Objects "stress=1000, checked" SPACEBOUND_GC_STRESS=1000 SPACEBOUND_GC_VERIFY=1 ROUNDS=50
run Objects "threads" ROUNDS=500 SPACEBOUND_GC_LOG=1
if grep -q " [1-9][0-9][0-9]* moved" "$NATIVE_OUT/Objects.err"; then ok "objects moved"; else bad "no object moved"; fi

if SPACEBOUND="$SPACEBOUND" examples/swift/run.sh >"$NATIVE_OUT/example.out" 2>"$NATIVE_OUT/example.err" &&
  cmp -s examples/swift/expected.txt "$NATIVE_OUT/example.out" &&
  grep -qF 'func slug(_ title: String?)' examples/swift/TextTools/Sources/TextTools/TextTools.swift; then
  ok "example"
else
  bad "example"; diff examples/swift/expected.txt "$NATIVE_OUT/example.out" || true; tail -5 "$NATIVE_OUT/example.err"
fi

# Advanced Swift interop: closures, interface delegates, generics, async.
ADV=$FIX/advanced
ADV_OUT=$NATIVE_OUT/advanced
rm -rf "$ADV_OUT"
mkdir -p "$ADV_OUT/classes" "$ADV_OUT/lib"
if javac -parameters --release 17 -d "$ADV_OUT/classes" "$ADV/src/adv"/*.java >"$ADV_OUT/javac.log" 2>&1 &&
  "$SPACEBOUND" swift --name Adv --export adv.Api --export adv.IntOp --export adv.Adder --export adv.Box \
    -o "$ADV_OUT/Adv" --jdk "$JAVA_HOME" "$ADV_OUT/classes" >"$ADV_OUT/Adv.log" 2>&1; then
  cp -R "$ADV/app" "$ADV_OUT/app"
  if swift build --package-path "$ADV_OUT/app" >"$ADV_OUT/app.log" 2>&1 &&
    "$(swift build --package-path "$ADV_OUT/app" --show-bin-path)/App" >"$ADV_OUT/app.out" 2>"$ADV_OUT/app.err" &&
    cmp -s "$ADV/expected.txt" "$ADV_OUT/app.out"; then
    ok "advanced Swift interop"
  else
    bad "advanced Swift interop"; diff "$ADV/expected.txt" "$ADV_OUT/app.out" 2>/dev/null | head -20 || true
    tail -10 "$ADV_OUT/app.log" "$ADV_OUT/app.err"
  fi
else
  bad "advanced Swift library"; tail -15 "$ADV_OUT/Adv.log"
fi

# --lib input for a Swift library.
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) SWIFT_LIB_TARGET=arm64-apple-macosx14.0 ;;
  Darwin-x86_64) SWIFT_LIB_TARGET=x86_64-apple-macosx14.0 ;;
  *) SWIFT_LIB_TARGET=$(clang -dumpmachine) ;;
esac
if (
  cd "$ADV_OUT/lib" &&
    "$SPACEBOUND" lib --name AdvSmall --target "$SWIFT_LIB_TARGET" \
      --root 'adv.Small.twice(I)I' "$ADV_OUT/classes" >"$ADV_OUT/lib.log" 2>&1
) &&
  "$SPACEBOUND" swift --name AdvSmallPack --export adv.Small \
    --lib "$ADV_OUT/lib/AdvSmall.sbmeta" --target "$SWIFT_LIB_TARGET" \
    -o "$ADV_OUT/AdvSmallPack" --jdk "$JAVA_HOME" >"$ADV_OUT/AdvSmallPack.log" 2>&1; then
  cp -R "$ADV/libapp" "$ADV_OUT/libapp"
  if swift build --package-path "$ADV_OUT/libapp" >"$ADV_OUT/libapp.log" 2>&1 &&
    [ "$("$(swift build --package-path "$ADV_OUT/libapp" --show-bin-path)/LibApp" 2>"$ADV_OUT/libapp.err")" = "42" ]; then
    ok "--lib Swift input"
  else
    bad "--lib Swift input"; tail -10 "$ADV_OUT/libapp.log"
  fi
else
  bad "--lib Swift input"; tail -15 "$ADV_OUT/lib.log" "$ADV_OUT/AdvSmallPack.log"
fi

if [ "$(uname -s)" = Darwin ]; then
  # Universal macOS package.
  if "$SPACEBOUND" swift --name AdvUni --export adv.Small --universal \
    -o "$ADV_OUT/AdvUni" --jdk "$JAVA_HOME" "$ADV_OUT/classes" >"$ADV_OUT/AdvUni.log" 2>&1; then
    uni_archive=$(find "$ADV_OUT/AdvUni" -name libCAdvUni.a -path '*macos-arm64_x86_64*' | head -1)
    if [ -n "$uni_archive" ] && lipo -info "$uni_archive" 2>/dev/null | grep -q 'arm64' &&
      lipo -info "$uni_archive" 2>/dev/null | grep -q 'x86_64'; then
      ok "universal macOS package"
    else
      bad "universal macOS package"
    fi
  else
    bad "universal macOS package"; tail -15 "$ADV_OUT/AdvUni.log"
  fi

  # iOS simulator app compile/link, and full --ios device+simulator package shape.
  IOS_SDK=$(xcrun --sdk iphonesimulator --show-sdk-path 2>/dev/null || true)
  if [ -n "$IOS_SDK" ]; then
    if "$SPACEBOUND" swift --name AdvIOS --export adv.Small --target arm64-apple-ios16.0-simulator \
      -o "$ADV_OUT/AdvIOS" --jdk "$JAVA_HOME" "$ADV_OUT/classes" >"$ADV_OUT/AdvIOS.log" 2>&1; then
      cp -R "$ADV/iosapp" "$ADV_OUT/ios-app"
      if swift build --package-path "$ADV_OUT/ios-app" --triple arm64-apple-ios16.0-simulator \
        --sdk "$IOS_SDK" >"$ADV_OUT/ios-app.log" 2>&1; then
        ok "iOS simulator package build"
      else
        bad "iOS simulator package build"; tail -15 "$ADV_OUT/ios-app.log"
      fi
    else
      bad "iOS simulator package"; tail -15 "$ADV_OUT/AdvIOS.log"
    fi
    if "$SPACEBOUND" swift --name AdvIOSAll --export adv.Small --ios \
      -o "$ADV_OUT/AdvIOSAll" --jdk "$JAVA_HOME" "$ADV_OUT/classes" >"$ADV_OUT/AdvIOSAll.log" 2>&1 &&
      grep -q 'ios-arm64' "$ADV_OUT/AdvIOSAll/CAdvIOSAll.xcframework/Info.plist" &&
      grep -q 'ios-arm64_x86_64-simulator' "$ADV_OUT/AdvIOSAll/CAdvIOSAll.xcframework/Info.plist"; then
      ok "iOS device and simulator slices"
    else
      bad "iOS device and simulator slices"; tail -15 "$ADV_OUT/AdvIOSAll.log"
    fi
  fi
fi

if [ "$fail" = 0 ]; then echo "SWIFT PASSED"; else echo "SWIFT FAILED"; fi
exit "$fail"
