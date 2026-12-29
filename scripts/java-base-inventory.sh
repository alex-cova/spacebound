#!/usr/bin/env bash
# Renew the inventory of java.base: run the suites with programs that record
# the methods they run, ask the compiler which methods it can compile, and
# write docs/java-base-*.tsv. A suite that fails stops it.
# Usage: scripts/java-base-inventory.sh [suites...]
# JAVA_HOME is a JDK 21 with jmods.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=${OUT:-/tmp/spacebound-java-base}
if [ $# -gt 0 ]; then
  suites=("$@")
else
  suites=(jvm core javabase xml serialization spring reflection phase9 classes streams gc v9 fwprobe phase6 enums https phase4 phase5)
fi
swift build -c release
rm -rf "$OUT"; mkdir -p "$OUT"
# The suites call the compiler by a path relative to the repository.
cat >.build/spacebound-coverage <<'W'
#!/usr/bin/env bash
real="$(cd "$(dirname "$0")" && pwd)/release/spacebound"
if [ "${1:-}" = build ]; then shift; exec "$real" build --coverage "$@"; fi
exec "$real" "$@"
W
chmod +x .build/spacebound-coverage
for suite in "${suites[@]}"; do
  SPACEBOUND_COVERAGE=$OUT/$suite.coverage SPACEBOUND=.build/spacebound-coverage scripts/check-$suite.sh >"$OUT/$suite.log" 2>&1 ||
    { echo "FAIL $suite"; tail -20 "$OUT/$suite.log"; exit 1; }
  echo "ok $suite"
done
.build/release/spacebound jdk-inventory --jdk "$JAVA_HOME" --probe --module java.base --stats-json "$OUT/probe.json" >"$OUT/probe.log"
python3 scripts/java-base-inventory.py "$OUT/probe.json" "$OUT"/*.coverage --out docs
