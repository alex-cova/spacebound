#!/usr/bin/env bash
# Class object and built-in class gate (needs javac and java 21 on PATH, plus that JDK's jmods).
# Builds each fixture with the default JDK slice and compares stdout, stderr,
# and exit status with the JVM, also while collecting garbage constantly.
# JOBS programs are built and run at a time (default 3).
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/spring
OUT=$FIX/build
NATIVE_OUT=/tmp/spacebound-spring

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

swift build
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT/classes" "$OUT/optional" "$NATIVE_OUT"
# The optional library is compiled against, then left out of the class path.
javac --release 17 -d "$OUT/optional" "$FIX"/missing/org/optional/*.java
OUT=$OUT/classes
javac --release 17 -cp "$FIX/build/optional" -d "$OUT" "$FIX"/src/*.java

fail=0
# The standard input of a program: the file next to its source, if there is one.
input_of() { # main-class
  if [ -f "$FIX/java21/$1.in" ]; then echo "$FIX/java21/$1.in"; else echo /dev/null; fi
}

compare() { # name program
  local name=$1 base="$NATIVE_OUT/$1" program="$NATIVE_OUT/$2" got=0 part bad=0
  "$program" >"$base.got.out" 2>"$base.got.err" <"$(input_of "$2")" || got=$?
  for part in out err; do
    diff -u "$program.want.$part" "$base.got.$part" || { echo "FAIL $name: std$part differs"; bad=1; }
  done
  [ "$(cat "$program.want.status")" = "$got" ] || {
    echo "FAIL $name: exit $(cat "$program.want.status") (JVM) vs $got (spacebound)"; bad=1
  }
  [ "$bad" = 1 ] || echo "ok $name"
}

# Builds a program once, then runs it as usual and while collecting garbage
# constantly. The names ending in -reflection or -once run only as usual.
check() { # name main-class classes[:classes...] [build flags...]
  local name=$1 main=$2 classes=$3 want=0; shift 3
  local base="$NATIVE_OUT/$name"
  local jvm_classes=$classes jvm_run=() flag
  # A plain JVM needs the inner archive explicitly on its classpath.
  if [ "$name" = NestedResources ]; then jvm_classes="$classes:$FIX/build/nested/BOOT-INF/lib/inner.jar"; fi
  # Options with one meaning on both sides, and the manifest of a program's jar.
  for flag in "$@"; do case "$flag" in --add-*) jvm_run+=("$flag") ;; esac; done
  if [ "$name" = ClosedMembers-jar ]; then jvm_run+=(-jar "$classes"); else jvm_run+=(-cp "$jvm_classes" "$main"); fi
  # A native program has no flight recorder.
  if [ "$main" = NoRecorder ]; then jvm_run=(-Djfr.unsupported.vm=true "${jvm_run[@]}"); fi
  java "${jvm_run[@]}" >"$base.want.out" 2>"$base.want.err" <"$(input_of "$main")" || want=$?
  echo "$want" >"$base.want.status"
  if ! "$SPACEBOUND" build -o "$base" --main-class "$main" --jdk "$JAVA_HOME" "$@" ${classes//:/ } \
    >"$base.build.log" 2>&1; then
    echo "FAIL $name: spacebound build failed"; tail -20 "$base.build.log"; return
  fi
  compare "$name" "$name"
  case "$name" in
    *-reflection | *-once) ;;
    *) SPACEBOUND_GC_STRESS=50 compare "$name-gc-stress" "$name" ;;
  esac
}

MAINS="ReflectArrays ConcurrentMaps Locks PropertyEditors CollectionViews CauseChain References ExceptionMethods Locations Urls Formats Atomics ByteStreams FileStreams CharSequences ThreadLocals MethodReferences FilePaths FileOperations FileContents FileUrls BigIntegers SmallCollections NumberMethods Decimals Dates Values StaticFields Patterns PatternMatches PatternEscapes Locales CharacterClasses SystemState ClassLoading Modules InheritedEquals ConcurrentQueues Futures StreamPieces TextFormats InheritedConstants Annotations ProxyClasses StackTexts StandardStreams StreamObjects ThreadSubclasses ThreadHandlers ForkJoin PoolUsers Addresses Sockets Networks PrintStreams SortedMaps HttpRequests ArrayKinds HostNames PublicMethods PatternNames FieldAccess VariableHandles NormalForms ClassObjects ClassTexts RawMemory DirectBuffers MethodHandleCalls"
CHECKS=()
for main in $MAINS; do CHECKS+=("$main $main $OUT"); done
# The JDK's own interfaces need reflection data only when proxies have them.
javac --release 17 -d "$FIX/build/proxies" "$FIX/src/PlatformProxies.java"
CHECKS+=("PlatformProxies PlatformProxies $FIX/build/proxies --reflection=app")
CHECKS+=("MissingClasses MissingClasses $OUT --missing-classes=runtime")
# A program can run with another version of a library than it was compiled with.
for version in old new; do javac --release 17 -d "$FIX/build/versions/$version" "$FIX/versions/$version"/shop/*.java; done
javac --release 17 -cp "$FIX/build/versions/old" -d "$FIX/build/versions/main" "$FIX/versions/OtherVersion.java"
CHECKS+=("OtherVersion OtherVersion $FIX/build/versions/main:$FIX/build/versions/new --missing-classes=runtime")
# Libraries often still compile for Java 8.
mkdir -p "$FIX/build/java8"
javac -Xlint:-options --release 8 -d "$FIX/build/java8" "$FIX"/java8/*.java
CHECKS+=("Legacy Legacy $FIX/build/java8")
javac --release 17 -d "$FIX/build/packages" $(find "$FIX/packages" -name '*.java')
# The manifest of a jar has the versions of its packages.
jar --create --file "$FIX/build/packages.jar" --manifest "$FIX/packages/manifest.txt" -C "$FIX/build/packages" .
CHECKS+=("Packages shop.Packages $FIX/build/packages" "Packages-jar shop.Packages $FIX/build/packages.jar")
# Methods that came after Java 17.
javac --release 21 -d "$FIX/build/java21" "$FIX"/java21/*.java
cp -R "$FIX/java21/words" "$FIX/build/java21"
for main in DateFormats EverydayMethods RandomNumbers TextSearch OpenConcurrency OpenStreams OpenText OpenBuffers OpenFiles OpenSystem OpenWalk Channels Cleaners MappedFiles VirtualThreads ProgramEnd LocaleParts Bundles ThreadTraces NoParameters EndingFiles JarConnections GenericTexts Interfaces LoaderPackages NamedMethods Management ModuleLayers NamedLookups InterfaceRefs ModuleChanges ConstantFields SignatureTypes SharedReads \
  RandomPatterns ConstantPatterns PatternFlags FormatArguments FormatByReference FormatByInterface FormatInField FormatInLambda LambdaClasses ZipFileSystems Charsets DisplayNames SystemStreams StandardInput Processes Deadlocks InheritedFields ParentTypes SpecialCalls ObjectCalls Encryption PublicKeys ThreadDetails HttpClients ArrayTypes SystemFigures ResourceTimes FastArithmetic WebServers OtherModules ByteViews UnsafeMembers ClosedMembers NamedStatics InheritedByInterface InterfaceSuper CaseRules FileWatching MoreServices QuotedClasses RevealedHandles NetworkPermissions NoRecorder RecordedEvents; do CHECKS+=("$main $main $FIX/build/java21"); done
CHECKS+=("ClosedMembers-options ClosedMembers $FIX/build/java21 --add-opens=java.base/java.lang=ALL-UNNAMED --add-exports=java.base/jdk.internal.misc=ALL-UNNAMED")
printf 'Main-Class: ClosedMembers\nAdd-Opens: java.base/java.util java.base/jdk.internal.misc\n' > "$FIX/build/opens.txt"
jar --create --file "$FIX/build/opens.jar" --manifest "$FIX/build/opens.txt" -C "$FIX/build/java21" .
CHECKS+=("ClosedMembers-jar ClosedMembers $FIX/build/opens.jar")
# Its many locales make too many objects for the other run.
CHECKS+=("AllLanguages-once AllLanguages $FIX/build/java21")
CHECKS+=("BeanDescriptions BeanDescriptions $FIX/build/java21 --reflection=app")
CHECKS+=("MadeLambdas MadeLambdas $FIX/build/java21 --reflection=app")
CHECKS+=("MoreCharsets-once MoreCharsets $FIX/build/java21" "SocketExtras SocketExtras $FIX/build/java21")
# Threads of the JDK keep calling for a program with remote objects.
CHECKS+=("Remotes-once Remotes $FIX/build/java21")
CHECKS+=("NamesByDns NamesByDns $FIX/build/java21")
# A program brings its own charset, as a service.
mkdir -p "$FIX/build/charsets"
javac --release 21 -d "$FIX/build/charsets" "$FIX/charsets/OwnCharsets.java"
cp -R "$FIX/charsets/META-INF" "$FIX/build/charsets"
CHECKS+=("OwnCharsets OwnCharsets $FIX/build/charsets")
CHECKS+=("MemberLists MemberLists $FIX/build/java21 --reflection=app")
CHECKS+=("NamedCalls NamedCalls $FIX/build/java21 --reflection=app")
# A jar gives a class only when something needs it.
jar --create --file "$FIX/build/never-made.jar" -C "$FIX/build/java21" .
CHECKS+=("NeverMade-jar NeverMade $FIX/build/never-made.jar")
CHECKS+=("QuotedClasses QuotedClasses $FIX/build/java21")
# Its 1,080 locales make too many objects for the other run.
CHECKS+=("AllLanguages-once AllLanguages $FIX/build/java21")
# A library with metadata for one of the methods of a class that the program makes by name.
mkdir -p "$FIX/build/named-library"
javac --release 17 -d "$FIX/build/named-library/lib" "$FIX"/named-library/lib/stock/*.java
javac --release 17 -Xlint:-deprecation -d "$FIX/build/named-library/app" "$FIX"/named-library/app/*.java
jar --create --file "$FIX/build/named-library/lib.jar" -C "$FIX/build/named-library/lib" . -C "$FIX/named-library/lib-files" .
CHECKS+=("NamedLibrary NamedLibrary $FIX/build/named-library/app:$FIX/build/named-library/lib.jar --reflection=app")
CHECKS+=("RandomValues RandomValues $FIX/build/java21")
# Files next to the classes, in a directory and in a jar.
mkdir -p "$FIX/build/nested/BOOT-INF/lib" "$FIX/build/members"
cp "$OUT/NestedResources.class" "$FIX/build/nested/"
printf '%044000d' 0 > "$FIX/build/members/message"
touch "$FIX/build/members/empty"
# NestedResources prints a hash of this one, which check-opt-levels.sh compares
# between two runs, so it must not have the time of the run in it.
jar --create --date=2026-01-01T00:00:00Z --file "$FIX/build/nested/BOOT-INF/lib/inner.jar" \
  -C "$FIX/build/members" empty -C "$FIX/build/members" message
jar cf "$FIX/build/outer.jar" -C "$FIX/build/nested" .
CHECKS+=("NestedResources NestedResources $FIX/build/outer.jar")

javac --release 17 -d "$FIX/build/resources" "$FIX/src/Resources.java"
cp -R "$FIX/resources/." "$FIX/build/resources"
jar --create --file "$FIX/build/resources.jar" -C "$FIX/build/resources" .
CHECKS+=("Resources Resources $FIX/build/resources" "Resources-jar Resources $FIX/build/resources.jar")
# Providers of services that files name, in a directory and in a jar.
mkdir -p "$FIX/build/services"
javac --release 17 -d "$FIX/build/services/lib" "$FIX"/services/lib/codec/*.java
javac --release 17 -cp "$FIX/build/services/lib" -d "$FIX/build/services/app" "$FIX"/services/app/shop/*.java
cp -R "$FIX/services/lib-files/." "$FIX/build/services/lib"
cp -R "$FIX/services/app-files/." "$FIX/build/services/app"
jar --create --file "$FIX/build/services/lib.jar" -C "$FIX/build/services/lib" .
CHECKS+=("Services shop.Services $FIX/build/services/app:$FIX/build/services/lib.jar")
# A provider of the JDK's pluggable host resolver, named by a service file.
mkdir -p "$FIX/build/resolvers"
javac --release 21 -d "$FIX/build/resolvers" "$FIX/resolver-src/Resolvers.java"
cp -R "$FIX/resolver-files/." "$FIX/build/resolvers/"
CHECKS+=("Resolvers Resolvers $FIX/build/resolvers")
# Classes named by META-INF/spring.factories, not by bytecode.
mkdir -p "$FIX/build/factories"
javac --release 17 -d "$FIX/build/factories/lib" "$FIX/factories/lib/org/springframework/core/io/support/SpringFactoriesLoader.java"
javac --release 17 -cp "$FIX/build/factories/lib" -d "$FIX/build/factories/app" "$FIX"/factories/app/shop/*.java
cp -R "$FIX/factories/lib-files/." "$FIX/build/factories/lib"
jar --create --file "$FIX/build/factories/lib.jar" -C "$FIX/build/factories/lib" .
CHECKS+=("Factories shop.Factories $FIX/build/factories/app:$FIX/build/factories/lib.jar --reflection=app --missing-classes=runtime")

# Classes and methods of a library that only reflection reaches.
mkdir -p "$FIX/build/library-calls"
javac --release 17 -d "$FIX/build/library-calls/lib" "$FIX"/library-calls/lib/mail/*.java
javac --release 17 -cp "$FIX/build/library-calls/lib" -d "$FIX/build/library-calls/app" "$FIX/library-calls/app/LibraryCalls.java"
cp -R "$FIX/library-calls/lib-files/." "$FIX/build/library-calls/lib"
jar --create --file "$FIX/build/library-calls/lib.jar" -C "$FIX/build/library-calls/lib" .
CHECKS+=("LibraryCalls LibraryCalls $FIX/build/library-calls/app:$FIX/build/library-calls/lib.jar --reflection=app --missing-classes=runtime")

# A framework in a jar that makes the program's objects by reflection.
mkdir -p "$FIX/build/framework"
javac --release 17 -d "$FIX/build/framework/lib" "$FIX"/framework/lib/wire/*.java
javac --release 17 -cp "$FIX/build/framework/lib" -d "$FIX/build/framework/app" "$FIX"/framework/app/shop/*.java
jar --create --file "$FIX/build/framework/lib.jar" -C "$FIX/build/framework/lib" .
CHECKS+=("Framework shop.App $FIX/build/framework/app:$FIX/build/framework/lib.jar --reflection=app")
javac -Xlint:-deprecation --release 17 -d "$FIX/build/new-instance" "$FIX"/new-instance/*.java
CHECKS+=("NewInstance NewInstance $FIX/build/new-instance --reflection=app")
# The default build also takes `java.util.logging` from the JDK.
javac --release 17 -d "$FIX/build/logging" "$FIX"/logging/*.java
CHECKS+=("Logging Logging $FIX/build/logging")
# Expressions name methods of the JDK that no code calls. The class that finds
# them has the name of Spring's.
javac --release 17 -d "$FIX/build/expressions" $(find "$FIX/expressions" -name '*.java')
cp -R "$FIX/expressions-files/." "$FIX/build/expressions"
CHECKS+=("Expressions shop.Expressions $FIX/build/expressions --reflection=app")
# Full reflection compiles every class in the inputs, but not every method of
# the JDK classes they use.
for main in ConcurrentMaps CollectionViews BeanProperties Members TypeAnnotations GenericTypes; do
  classes=$FIX/build/$main
  mkdir -p "$classes"
  javac --release 17 -d "$classes" "$FIX/src/$main.java"
  CHECKS+=("$main-reflection $main $classes --reflection=full")
done

# A build keeps about one core busy, so JOBS of them run at a time. Reports
# are printed in order at the end.
JOBS=${JOBS:-3}
lane() {
  local i
  for ((i = $1; i < ${#CHECKS[@]}; i += JOBS)); do
    # Unquoted on purpose: name, class, directory and flags have no spaces.
    check ${CHECKS[$i]} >"$NATIVE_OUT/report.$i" 2>&1
  done
}
for ((n = 0; n < JOBS; n++)); do lane "$n" & done
wait
for ((i = 0; i < ${#CHECKS[@]}; i++)); do
  cat "$NATIVE_OUT/report.$i"
  # A check that ended early printed neither.
  if grep -q '^FAIL' "$NATIVE_OUT/report.$i" || ! grep -q '^ok' "$NATIVE_OUT/report.$i"; then fail=1; fi
done

# Without a format for dates, a program has none of the code that prints them.
# Executables are linked without a symbol table now, so look for the class name
# in the metadata strings instead.
for main in FormatArguments FormatInField; do
  dates=$(strings -a "$NATIVE_OUT/$main" | grep -c 'java/time/format/DateTimeFormatter' || true)
  if { [ "$main" = FormatArguments ] && [ "$dates" = 0 ]; } || { [ "$main" != FormatArguments ] && [ "$dates" != 0 ]; }; then
    echo "ok $main-size"
  else
    echo "FAIL $main-size: $dates references to java.time.format"; fail=1
  fi
done

# Without the option a class that nothing provides still fails the build.
if "$SPACEBOUND" build -o "$NATIVE_OUT/missing-error" --main-class MissingClasses --jdk "$JAVA_HOME" \
  "$OUT" >"$NATIVE_OUT/missing-error.log" 2>&1; then
  echo "FAIL missing-error: the build passed"; fail=1
elif grep -q "unloaded class org/optional/Widget" "$NATIVE_OUT/missing-error.log"; then
  echo "ok missing-error"
else
  echo "FAIL missing-error: unexpected diagnostics"; tail -20 "$NATIVE_OUT/missing-error.log"; fail=1
fi

if [ "$fail" = 0 ]; then echo "SPRING PASSED"; else echo "SPRING FAILED"; exit 1; fi
