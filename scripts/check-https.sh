#!/usr/bin/env bash
# TLS gate (needs the tools of a JDK 21 on PATH, plus that JDK's jmods, and
# OpenSSL on Linux). Makes certificates, starts servers for them on the JVM, and
# compares a client with the JVM: stdout, stderr and exit status, also while
# collecting garbage constantly. Nothing outside this computer is asked.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/https
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-https

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

fail=0
# runtime/classes is compiled with JDK 21, so only that one can compare it.
if ! grep -q '^JAVA_VERSION="21' "$JAVA_HOME/release"; then echo "skip runtime-classes: needs JDK 21"
elif scripts/build-runtime-classes.sh --check; then echo "ok runtime-classes"
else echo "FAIL runtime-classes"; fail=1; fi

sb_build
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT/own" "$OUT/classes" "$OUT/client" "$OUT/stores" "$OUT/server" "$NATIVE_OUT"
javac --release 17 -d "$OUT/classes" "$FIX/HttpsRequests.java"
javac -d "$OUT/client" "$FIX/ClientRequests.java"
javac -d "$OUT/stores" "$FIX/TrustStores.java"
javac -d "$OUT/server" "$FIX/Server.java"
javac -d "$OUT/own" "$FIX/OwnServer.java"
"$FIX/keys.sh" "$OUT/keys"

java -cp "$OUT/server" Server "$OUT/keys" "$OUT/ports" >"$OUT/server.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for ((i = 0; i < 300; i++)); do
  [ -f "$OUT/ports" ] && break
  sleep 0.1
done
[ -f "$OUT/ports" ] || { echo "FAIL server: did not start"; cat "$OUT/server.log"; exit 1; }

run() { # name command...
  local name=$1 code=0; shift
  "$@" >"$NATIVE_OUT/$name.out" 2>"$NATIVE_OUT/$name.err" &
  local child=$! ticks=0
  while kill -0 "$child" 2>/dev/null; do
    if [ "$ticks" -ge 600 ]; then
      kill -9 "$child" 2>/dev/null || true
      echo "FAIL $name: timed out after 60s" >>"$NATIVE_OUT/$name.err"
      code=124
      break
    fi
    sleep 0.1
    ticks=$((ticks + 1))
  done
  if [ "$code" = 0 ]; then
    wait "$child" || code=$?
  else
    wait "$child" 2>/dev/null || true
  fi
  echo "$code" >"$NATIVE_OUT/$name.status"
}

# Shows how the client went, on the JVM, natively, and natively under constant collection.
check() { # class directory
  local class=$1 classes=$2 name part bad
  run "$class.want" java -Djavax.net.ssl.trustStore="$OUT/keys/trust.p12" \
    -Djavax.net.ssl.trustStorePassword=password -cp "$classes" "$class" "$OUT/ports"
  if ! "$SPACEBOUND" build -o "$NATIVE_OUT/$class" --main-class "$class" --jdk "$JAVA_HOME" \
    "$classes" >"$NATIVE_OUT/$class.log" 2>&1; then
    echo "FAIL $class: spacebound build failed"; tail -20 "$NATIVE_OUT/$class.log"; fail=1; return
  fi
  SSL_CERT_FILE=$OUT/keys/authority.pem run "$class.got" "$NATIVE_OUT/$class" "$OUT/ports"
  SSL_CERT_FILE=$OUT/keys/authority.pem SPACEBOUND_GC_STRESS=50 run "$class-gc-stress.got" "$NATIVE_OUT/$class" "$OUT/ports"
  for name in "$class" "$class-gc-stress"; do
    bad=0
    for part in out err status; do
      diff -u "$NATIVE_OUT/$class.want.$part" "$NATIVE_OUT/$name.got.$part" || bad=1
    done
    if [ "$bad" = 0 ]; then echo "ok $name"; else echo "FAIL $name"; fail=1; fi
  done
}

check HttpsRequests "$OUT/classes"
check ClientRequests "$OUT/client"
check TrustStores "$OUT/stores"
check OwnServer "$OUT/own"
exit "$fail"
