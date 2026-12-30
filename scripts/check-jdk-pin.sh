#!/usr/bin/env bash
# Verify that a CI JDK is exactly the pinned vendor and update.
# Usage: scripts/check-jdk-pin.sh <java-executable> <version-prefix>
set -euo pipefail

java=${1:?usage: check-jdk-pin.sh <java> <version-prefix>}
want=${2:?usage: check-jdk-pin.sh <java> <version-prefix>}
[ -x "$java" ] || { echo "JDK executable not found: $java" >&2; exit 2; }

props=$("$java" -XshowSettings:properties -version 2>&1)
version=$(printf '%s\n' "$props" | sed -n 's/^ *java\.version = //p' | head -1)
vendor=$(printf '%s\n' "$props" | sed -n 's/^ *java\.vendor = //p' | head -1)
home=$(printf '%s\n' "$props" | sed -n 's/^ *java\.home = //p' | head -1)

case "$version" in
  "$want"*) ;;
  *)
    echo "JDK version mismatch: expected $want*, found ${version:-unknown} ($home)" >&2
    exit 1
    ;;
esac
case "$vendor" in
  *Amazon*)
    ;;
  *)
    echo "JDK vendor mismatch: expected Amazon Corretto, found ${vendor:-unknown} ($home)" >&2
    exit 1
    ;;
esac
[ -f "$home/jmods/java.base.jmod" ] || {
  echo "JDK has no jmods/java.base.jmod: $home" >&2
  exit 2
}
echo "ok jdk (${version}, ${vendor}, ${home})"
