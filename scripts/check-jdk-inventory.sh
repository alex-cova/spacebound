#!/usr/bin/env bash
# Coverage baseline: classify every method in every JMOD of the selected JDK.
# Concrete methods are not_attempted until --probe. A one-module probe checks
# that other modules keep their totals and that blockers name a method.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
OUT=$SB_CHECK_TMP/spacebound-jdk-inventory

command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }
# The counts of this gate are those of the JMODs, so it pins that source.
[ -d "$JAVA_HOME/jmods" ] || { echo "JDK has no jmods ($JAVA_HOME)"; exit 2; }
[ -f "$JAVA_HOME/release" ] || { echo "JDK has no release file"; exit 2; }

sb_build
rm -rf "$OUT"
mkdir -p "$OUT"

fail=0

set +e
"$SPACEBOUND" jdk-inventory >"$OUT/no-jdk.log" 2>&1
code=$?
set -e
if [ "$code" != 2 ] || ! grep -F -- '--jdk is required' "$OUT/no-jdk.log" >/dev/null; then
  echo "FAIL missing --jdk (exit $code)"; cat "$OUT/no-jdk.log"; fail=1
else
  echo "ok missing --jdk exits 2"
fi

set +e
"$SPACEBOUND" jdk-inventory --platform-source jmod --jdk "$JAVA_HOME" --module not.a.module >"$OUT/bad-module.log" 2>&1
code=$?
set -e
if [ "$code" != 2 ] || ! grep -F -- '--module requires --probe' "$OUT/bad-module.log" >/dev/null; then
  echo "FAIL --module without --probe (exit $code)"; cat "$OUT/bad-module.log"; fail=1
else
  echo "ok --module without --probe exits 2"
fi

set +e
"$SPACEBOUND" jdk-inventory --platform-source jmod --jdk "$JAVA_HOME" --probe --module not.a.module >"$OUT/unknown-module.log" 2>&1
code=$?
set -e
if [ "$code" = 0 ] || ! grep -F 'not.a.module' "$OUT/unknown-module.log" >/dev/null; then
  echo "FAIL unknown --module (exit $code)"; cat "$OUT/unknown-module.log"; fail=1
else
  echo "ok unknown --module rejected"
fi

set +e
"$SPACEBOUND" jdk-inventory --platform-source jmod --jdk "$JAVA_HOME" --stats-json "$OUT/classify.json" \
  >"$OUT/classify.txt" 2>"$OUT/classify.err"
code=$?
set -e
if [ "$code" != 0 ]; then
  echo "FAIL classify (exit $code)"; cat "$OUT/classify.txt" "$OUT/classify.err"; fail=1
fi

if [ "$fail" = 0 ]; then
  if ! grep -F 'not attempted' "$OUT/classify.txt" >/dev/null; then
    echo "FAIL classify text does not say not attempted"; fail=1
  fi
  python3 - "$OUT/classify.json" "$JAVA_HOME/release" "$OUT/classify.txt" <<'PY' || fail=1
import json, re, sys
report = json.load(open(sys.argv[1]))
release = {}
for line in open(sys.argv[2]):
    line = line.strip()
    if "=" not in line:
        continue
    key, value = line.split("=", 1)
    if len(value) >= 2 and value[0] == '"' and value[-1] == '"':
        value = value[1:-1]
    release[key] = value
jdk = report["openjdk"]
expect = {
    "implementor": "IMPLEMENTOR",
    "implementor_version": "IMPLEMENTOR_VERSION",
    "java_runtime_version": "JAVA_RUNTIME_VERSION",
    "java_version": "JAVA_VERSION",
    "os_arch": "OS_ARCH",
    "os_name": "OS_NAME",
    "source": "SOURCE",
}
for field, key in expect.items():
    if jdk[field] != release.get(key, ""):
        raise SystemExit(f"identity {field}={jdk[field]!r} release {release.get(key)!r}")
abi = int(re.search(r"runtimeABIVersion = (\d+)", open("Sources/Driver/Toolchain.swift").read()).group(1))
if report["runtime_abi"] != abi:
    raise SystemExit(f"runtime ABI {report['runtime_abi']}")
if report["probe"] is not False:
    raise SystemExit("probe flag set on classification")
if report["probed_modules"] != []:
    raise SystemExit(f"probed modules {report['probed_modules']}")
if report["blocked_methods"] or report["blocker_groups"]:
    raise SystemExit("classification reported blockers")
mods = report["modules"]
if not mods:
    raise SystemExit("no modules")
names = [m["name"] for m in mods]
if names != sorted(names):
    raise SystemExit("modules are not sorted")
if "java.base" not in names:
    raise SystemExit("java.base missing")
keys = (
    "classes", "unparsed_classes", "methods_total", "abstract", "native_bound",
    "native_unbound", "runtime_hook", "concrete", "compiled", "blocked", "not_attempted",
)
sums = {k: 0 for k in keys}
for m in mods:
    parts = m["abstract"] + m["native_bound"] + m["native_unbound"] + m["runtime_hook"] + m["concrete"]
    if parts != m["methods_total"]:
        raise SystemExit(f"{m['name']} methods do not partition: {parts} != {m['methods_total']}")
    if m["compiled"] != 0 or m["blocked"] != 0 or m["not_attempted"] != m["concrete"]:
        raise SystemExit(
            f"{m['name']} classification looks probed: "
            f"compiled={m['compiled']} blocked={m['blocked']} not_attempted={m['not_attempted']} concrete={m['concrete']}")
    if m["probed"]:
        raise SystemExit(f"{m['name']} marked probed")
    if m["classes"] < 1:
        raise SystemExit(f"{m['name']} has no classes")
    for k in keys:
        sums[k] += m[k]
total = report["totals"]
if total["name"] != "TOTAL":
    raise SystemExit("totals name")
for k in keys:
    if total[k] != sums[k]:
        raise SystemExit(f"total {k} {total[k]} != sum {sums[k]}")
text = open(sys.argv[3]).read().splitlines()
total_lines = [line for line in text if line.startswith("TOTAL")]
if len(total_lines) != 1:
    raise SystemExit(f"TOTAL rows {len(total_lines)}")
# Every module name appears as a row, so a subset probe cannot hide the rest.
for name in names:
    if not any(line.startswith(name + " ") or line.startswith(name + "\t") for line in text):
        # padded name is left-aligned in a 28-wide column
        if not any(line[:28].rstrip() == name for line in text):
            raise SystemExit(f"stdout missing {name}")
base = next(m for m in mods if m["name"] == "java.base")
print(
    "ok classify %s modules=%d classes=%d methods=%d concrete=%d not_attempted=%d java.base_classes=%d"
    % (jdk["java_runtime_version"], len(mods), total["classes"], total["methods_total"],
       total["concrete"], total["not_attempted"], base["classes"]))
print(
    "ok identity %s %s abi=%s target=%s"
    % (jdk["implementor_version"], jdk["os_name"], report["runtime_abi"], report["target"]))
PY
fi

# Probe the smallest module that has concrete methods. Every other module
# must stay not_attempted, with its class and method totals unchanged.
if [ "$fail" = 0 ]; then
  MOD=$(python3 - "$OUT/classify.json" <<'PY'
import json, sys
mods = json.load(open(sys.argv[1]))["modules"]
cands = [m for m in mods if m["concrete"] > 0]
cands.sort(key=lambda m: (m["concrete"], m["name"]))
print(cands[0]["name"])
PY
)
  echo "probing smallest module: $MOD"
  set +e
  "$SPACEBOUND" jdk-inventory --platform-source jmod --jdk "$JAVA_HOME" --probe --module "$MOD" \
    --stats-json "$OUT/probe.json" >"$OUT/probe.txt" 2>"$OUT/probe.err"
  code=$?
  set -e
  if [ "$code" != 0 ]; then
    echo "FAIL probe $MOD (exit $code)"; cat "$OUT/probe.txt" "$OUT/probe.err"; fail=1
  else
    python3 - "$OUT/classify.json" "$OUT/probe.json" "$OUT/probe.txt" "$MOD" <<'PY' || fail=1
import json, sys
classify = json.load(open(sys.argv[1]))
probe = json.load(open(sys.argv[2]))
text = open(sys.argv[3]).read()
mod = sys.argv[4]
if probe["probe"] is not True:
    raise SystemExit("probe flag")
if probe["probed_modules"] != [mod]:
    raise SystemExit(f"probed {probe['probed_modules']}")
if "not attempted" in text:
    raise SystemExit("probe report says not attempted")
if f"probe: 1 module" not in text:
    raise SystemExit("probe header missing")
by_c = {m["name"]: m for m in classify["modules"]}
by_p = {m["name"]: m for m in probe["modules"]}
if set(by_c) != set(by_p):
    raise SystemExit("module set changed under probe")
stable = (
    "classes", "unparsed_classes", "methods_total", "abstract", "native_bound",
    "native_unbound", "runtime_hook", "concrete",
)
for name, before in by_c.items():
    after = by_p[name]
    for k in stable:
        if before[k] != after[k]:
            raise SystemExit(f"{name} {k} changed {before[k]} -> {after[k]}")
    if name == mod:
        if after["not_attempted"] != 0:
            raise SystemExit(f"{name} not_attempted {after['not_attempted']}")
        if after["compiled"] + after["blocked"] != after["concrete"]:
            raise SystemExit(
                f"{name} compiled {after['compiled']} + blocked {after['blocked']} != concrete {after['concrete']}")
        if not after["probed"]:
            raise SystemExit(f"{name} not marked probed")
    else:
        if after["compiled"] or after["blocked"] or after["not_attempted"] != after["concrete"] or after["probed"]:
            raise SystemExit(f"{name} was affected by probing {mod}")
blocked = probe["blocked_methods"]
if len(blocked) != probe["totals"]["blocked"]:
    raise SystemExit("blocked method list length")
groups = probe["blocker_groups"]
if sum(g["count"] for g in groups) != len(blocked):
    raise SystemExit("blocker groups do not cover blocked methods")
for item in blocked:
    if item["module"] != mod:
        raise SystemExit(f"blocked method from {item['module']}")
    if not item["message"] or not item["blocker"] or not item["class_name"] or not item["name"]:
        raise SystemExit(f"incomplete blocker {item}")
row = by_p[mod]
print(
    "ok probe %s compiled=%d blocked=%d groups=%d (other modules unchanged)"
    % (mod, row["compiled"], row["blocked"], len(groups)))
if groups:
    print("ok top blocker %d\t%s" % (groups[0]["count"], groups[0]["blocker"]))
PY
  fi
fi

if [ "$fail" != 0 ]; then
  echo "JDK INVENTORY FAILED"
  exit 1
fi
echo "JDK INVENTORY PASSED"
