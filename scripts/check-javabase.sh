#!/usr/bin/env bash
# Focused java.base gaps: Class metadata, the host locale adapter's display
# strings, Optional/reflection/method handles, String/builder/Pattern APIs,
# virtual-thread state paths, Module access and ConstantPool explicit rejection.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/javabase
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-javabase

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

sb_build
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT/plain" "$OUT/host" "$OUT/carrier" "$OUT/base" "$OUT/app" "$NATIVE_OUT"

javac --release 21 -d "$OUT/plain" "$FIX"/src/ClassMetadata.java "$FIX"/src/OptionalReflection.java "$FIX"/src/ApiGaps.java "$FIX"/src/VirtualThreadPaths.java "$FIX"/src/RuntimeApis.java "$FIX"/src/CaseMapping.java "$FIX"/src/LibraryGaps.java "$FIX"/src/Interrupts.java "$FIX"/src/XmlSignatures.java "$FIX"/src/AesModes.java "$FIX"/src/ConsoleProbe.java "$FIX"/src/Timestamps.java "$FIX"/src/MhUtilVarHandles.java
javac --release 21 --patch-module java.base="$FIX/src/modulebase" -d "$OUT/base" \
  "$FIX"/src/modulebase/java/lang/ModuleAccessBase.java
javac --release 21 -cp "$OUT/base" -d "$OUT/app" "$FIX"/src/moduleapp/fixture/app/ModuleAccess.java
EXPORTS="--add-exports java.base/sun.util.locale.provider=ALL-UNNAMED --add-exports java.base/sun.text.spi=ALL-UNNAMED --add-exports java.base/sun.util.spi=ALL-UNNAMED"
# HostLocale calls a method of the JDK's host locale adapter that JDK 27 does not
# have, so from there on not even the JVM can run it.
FEATURE=$(sed -n 's/^JAVA_VERSION="\([0-9]*\).*/\1/p' "$JAVA_HOME/release")
[ "$FEATURE" -ge 27 ] || javac -source 21 -target 21 $EXPORTS -d "$OUT/host" "$FIX"/src/HostLocale.java
CARRIER_EXPORTS="--add-exports java.base/jdk.internal.misc=ALL-UNNAMED"
# ThreadCarrier calls `CarrierThreadLocal.isPresent`, which JDK 25 and newer do not have.
[ "$FEATURE" -ge 25 ] || javac -source 21 -target 21 $CARRIER_EXPORTS -d "$OUT/carrier" "$FIX"/src/ThreadCarrier.java

fail=0
check() { # name main-class classes-dir [jvm flags...]
  local name=$1 main=$2 classes=$3 want=0 got=0 part bad=0; shift 3
  local base="$NATIVE_OUT/$name"
  java "$@" -cp "$classes" "$main" >"$base.want.out" 2>"$base.want.err" || want=$?
  if ! "$SPACEBOUND" build -o "$base" --main-class "$main" --jdk "$JAVA_HOME" ${classes//:/ } \
    >"$base.build.log" 2>&1; then
    echo "FAIL $name: spacebound build failed"; tail -20 "$base.build.log"; fail=1; return
  fi
  "$base" >"$base.got.out" 2>"$base.got.err" || got=$?
  for part in out err; do
    diff -u "$base.want.$part" "$base.got.$part" || { echo "FAIL $name: std$part differs"; bad=1; }
  done
  [ "$want" = "$got" ] || { echo "FAIL $name: exit $want (JVM) vs $got (spacebound)"; bad=1; }
  if [ "$bad" = 0 ]; then echo "ok $name"; else fail=1; fi
}

check ClassMetadata ClassMetadata "$OUT/plain"
if [ "$FEATURE" -ge 27 ]; then echo "skip HostLocale: JDK $FEATURE cannot run it"
else check HostLocale HostLocale "$OUT/host" $EXPORTS; fi
check OptionalReflection OptionalReflection "$OUT/plain"
if [ "$FEATURE" -ge 25 ]; then echo "skip ThreadCarrier: JDK $FEATURE cannot run it"
else check ThreadCarrier ThreadCarrier "$OUT/carrier" $CARRIER_EXPORTS; fi
check ApiGaps ApiGaps "$OUT/plain"
check VirtualThreadPaths VirtualThreadPaths "$OUT/plain"
check RuntimeApis RuntimeApis "$OUT/plain"
check CaseMapping CaseMapping "$OUT/plain"
check LibraryGaps LibraryGaps "$OUT/plain"
check Interrupts Interrupts "$OUT/plain"
check XmlSignatures XmlSignatures "$OUT/plain"
check AesModes AesModes "$OUT/plain"
check ConsoleProbe ConsoleProbe "$OUT/plain"
check Timestamps Timestamps "$OUT/plain"
check MhUtilVarHandles MhUtilVarHandles "$OUT/plain"

# The console under a terminal, with a line read and a line written.
pty_capture() { # output command...
  python3 - "$@" <<'PYTHON'
import os, pty, select, subprocess, sys, time
out, command = sys.argv[1], sys.argv[2:]
master, slave = pty.openpty()
process = subprocess.Popen(command, stdin=slave, stdout=slave, stderr=slave, close_fds=True)
os.close(slave)
try:
    try:
        os.write(master, b"console-line\n")
    except OSError:
        pass
    data = b""
    deadline = time.time() + 20
    while time.time() < deadline:
        ready, _, _ = select.select([master], [], [], 0.1)
        if ready:
            try:
                part = os.read(master, 4096)
            except OSError:
                break
            if not part:
                break
            data += part
        elif process.poll() is not None:
            break
    with open(out, "wb") as file:
        file.write(data.replace(b"\r\n", b"\n"))
finally:
    os.close(master)
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()
PYTHON
}
if command -v python3 >/dev/null; then
  pty_capture "$NATIVE_OUT/ConsoleProbe.pty.want" java -cp "$OUT/plain" ConsoleProbe
  pty_capture "$NATIVE_OUT/ConsoleProbe.pty.got" "$NATIVE_OUT/ConsoleProbe"
  if diff -u "$NATIVE_OUT/ConsoleProbe.pty.want" "$NATIVE_OUT/ConsoleProbe.pty.got" &&
    grep -q '^console=terminal$' "$NATIVE_OUT/ConsoleProbe.pty.got" &&
    grep -q '^read=console-line$' "$NATIVE_OUT/ConsoleProbe.pty.got"; then
    echo "ok ConsoleProbe-terminal"
  else
    echo "FAIL ConsoleProbe-terminal"; fail=1
  fi
else
  echo "skip ConsoleProbe-terminal: no python3"
fi

if [ "$FEATURE" -ge 25 ]; then
  mkdir -p "$OUT/v25"
  javac -d "$OUT/v25" "$FIX"/src25/VirtualThreadScheduler.java
  if ! "$SPACEBOUND" build -o "$NATIVE_OUT/VirtualThreadScheduler" --main-class VirtualThreadScheduler \
    --jdk "$JAVA_HOME" "$OUT/v25" >"$NATIVE_OUT/VirtualThreadScheduler.build.log" 2>&1; then
    echo "FAIL VirtualThreadScheduler: spacebound build failed"; tail -20 "$NATIVE_OUT/VirtualThreadScheduler.build.log"; fail=1
  elif "$NATIVE_OUT/VirtualThreadScheduler" >"$NATIVE_OUT/VirtualThreadScheduler.got" 2>&1 &&
    diff -u - "$NATIVE_OUT/VirtualThreadScheduler.got" <<'EOF'
bean=true
parallelism=2147483647
pool=-1
mounted=-1
queued=-1
set=java.lang.UnsupportedOperationException
virtual=true state=TERMINATED
EOF
  then
    echo "ok VirtualThreadScheduler"
  else
    echo "FAIL VirtualThreadScheduler"; cat "$NATIVE_OUT/VirtualThreadScheduler.got"; fail=1
  fi
else
  echo "skip VirtualThreadScheduler: needs JDK 25 or newer"
fi

# Sealing is in the manifest, so this one is a jar.
mkdir -p "$OUT/sealed"
javac --release 21 -d "$OUT/sealed/classes" "$FIX"/src/sealedpkg/Sealing.java
echo "Sealed: true" >"$OUT/sealed/manifest"
jar cfm "$OUT/sealed/sealed.jar" "$OUT/sealed/manifest" -C "$OUT/sealed/classes" .
check Sealing sealedpkg.Sealing "$OUT/sealed/sealed.jar"
check ModuleAccess fixture.app.ModuleAccess "$OUT/base:$OUT/app" \
  --patch-module "java.base=$OUT/base"

mkdir -p "$OUT/cp"
javac -source 21 -target 21 --add-exports java.base/jdk.internal.reflect=ALL-UNNAMED \
  -d "$OUT/cp" "$FIX"/src/ConstantPoolProbe.java
if ! "$SPACEBOUND" build -o "$NATIVE_OUT/ConstantPoolProbe" --main-class ConstantPoolProbe \
  --jdk "$JAVA_HOME" "$OUT/cp" >"$NATIVE_OUT/ConstantPoolProbe.build.log" 2>&1; then
  echo "FAIL ConstantPoolProbe: spacebound build failed"; tail -20 "$NATIVE_OUT/ConstantPoolProbe.build.log"; fail=1
elif "$NATIVE_OUT/ConstantPoolProbe" >"$NATIVE_OUT/ConstantPoolProbe.out" 2>&1 &&
  grep -q "unsupported=jdk.internal.reflect.ConstantPool is not available in a native image" \
    "$NATIVE_OUT/ConstantPoolProbe.out"; then
  echo "ok ConstantPoolProbe"
else
  echo "FAIL ConstantPoolProbe: unexpected output"; cat "$NATIVE_OUT/ConstantPoolProbe.out"; fail=1
fi

if [ "$fail" = 0 ]; then echo "JAVABASE PASSED"; else echo "JAVABASE FAILED"; exit 1; fi
