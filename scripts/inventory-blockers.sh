#!/usr/bin/env bash
# Parse spacebound build logs into grouped blocker JSON (inventoryBlockerGroup rules).
# Baseline refresh via --run uses default inventory=full (not --inventory fail-fast).
set -euo pipefail
cd "$(dirname "$0")/.."

command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

SPACEBOUND=.build/debug/spacebound
RUN=0
BASELINE=""
LOG=""

usage() {
  echo "usage: $0 [--run] [--baseline PATH] [LOGFILE]" >&2
  echo "  LOGFILE     spacebound build stderr/stdout log (default: read stdin)" >&2
  echo "  --run       build test.jar and write log to /tmp/test-jar-blockers.log" >&2
  echo "  --baseline  also write counts JSON to PATH" >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --run) RUN=1; shift ;;
    --baseline)
      shift
      [ $# -gt 0 ] || usage
      BASELINE="$1"
      shift
      ;;
    -h|--help) usage ;;
    -*)
      echo "unknown option: $1" >&2
      usage
      ;;
    *)
      [ -z "$LOG" ] || usage
      LOG="$1"
      shift
      ;;
  esac
done

if [ "$RUN" = 1 ]; then
  [ -f test.jar ] || { echo "need test.jar at repo root" >&2; exit 2; }
  swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
  LOG=/tmp/test-jar-blockers.log
  set +e
  "$SPACEBOUND" build test.jar -o /tmp/test-native \
    --stats-json /tmp/test-jar-stats.json \
    2>&1 | tee "$LOG" >/dev/null
  build_code=${PIPESTATUS[0]}
  set -e
  # Rejected full-jar builds exit 1 with diagnostics.
  if [ "$build_code" != 1 ]; then
    echo "unexpected build exit $build_code (expected 1)" >&2
    exit 1
  fi
fi

python3 - "$LOG" "$BASELINE" <<'PY'
import json, re, sys
from collections import defaultdict
from datetime import datetime, timezone

log_path = sys.argv[1]
baseline_path = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else ""

# owner.method(descriptor) @offset: message
diag_re = re.compile(
    r"^([^\s:@]+)\.([^(]+)(\([^)]*\)[^@]*) @(\d+): (.+)$"
)


def inventory_blocker_group(message: str) -> str:
    if message.startswith("class literals need reflection"):
        return "class literals need reflection (unsupported)"
    if message.startswith("only StringConcatFactory") or message.startswith(
        "unsupported invokedynamic bootstrap"
    ):
        return "unsupported invokedynamic bootstrap"
    return message


def read_lines(path: str):
    if path:
        with open(path, encoding="utf-8", errors="replace") as f:
            yield from f
    else:
        yield from sys.stdin


counts: dict[str, int] = defaultdict(int)
samples: dict[str, list[str]] = defaultdict(list)
total = 0
for line in read_lines(log_path):
    line = line.rstrip("\n")
    if line.startswith("Error: "):
        line = line[len("Error: ") :]
    m = diag_re.match(line)
    if not m:
        continue
    total += 1
    message = m.group(5)
    group = inventory_blocker_group(message)
    counts[group] += 1
    if len(samples[group]) < 5:
        samples[group].append(line)

out_groups = sorted(
    (
        {"group": g, "count": counts[g], "samples": samples[g]}
        for g in counts
    ),
    key=lambda x: (-x["count"], x["group"]),
)

doc = {
    "generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "total": total,
    "groups": out_groups,
}

if baseline_path:
    baseline = {
        "generated": doc["generated"],
        "total": doc["total"],
        "groups": {g["group"]: g["count"] for g in out_groups},
    }
    with open(baseline_path, "w", encoding="utf-8") as f:
        json.dump(baseline, f, indent=2, sort_keys=True)
        f.write("\n")

json.dump(doc, sys.stdout, indent=2)
sys.stdout.write("\n")
PY