#!/usr/bin/env bash
# GraalVM Native Image on the same inputs as Spacebound, for comparison.
#   graal_compare.sh GRAALVM_HOME WORK RESULTS.jsonl NAME MAIN_CLASS CLASSPATH [runs]
# Each run builds into an empty directory: Native Image keeps no cache between
# builds, so every build is a cold build.
set -euo pipefail
graal=$1 work=$2 results=$3 name=$4 main=$5 classpath=$6 runs=${7:-3}
for ((run = 1; run <= runs; run++)); do
  dir=$work/graal-$name-$run
  rm -rf "$dir"; mkdir -p "$dir"
  load=$(sysctl -n vm.loadavg | awk '{print $2}')
  /usr/bin/time -l -o "$dir/time.txt" "$graal/bin/native-image" --no-fallback -cp "$classpath" "$main" \
    -o "$dir/app" >"$dir/build.log" 2>&1
  python3 - "$dir" "$name" "$run" "$load" "$results" <<'PY'
import json, os, re, subprocess, sys, time
d, name, run, load, results = sys.argv[1:]
log = open(d + "/build.log").read(); timing = open(d + "/time.txt").read()
def find(pattern, text):
    m = re.search(pattern, text); return float(m.group(1)) if m else None
walls = []
for _ in range(20):
    start = time.perf_counter(); subprocess.run([d + "/app"], stdout=subprocess.DEVNULL, check=False)
    walls.append(time.perf_counter() - start)
subprocess.run(["strip", "-o", d + "/app.stripped", d + "/app"], stderr=subprocess.DEVNULL)
record = {"tool": "graalvm-native-image", "workload": name, "run": int(run), "loadavg_before": float(load),
          "wall_s": find(r"([\d.]+) real", timing), "user_s": find(r"([\d.]+) user", timing),
          "sys_s": find(r"([\d.]+) sys", timing),
          "driver_max_rss_bytes": find(r"(\d+)\s+maximum resident set size", timing),
          "builder_peak_rss_gb": find(r"Peak RSS: ([\d.]+)GB", log),
          "size_bytes": os.path.getsize(d + "/app"),
          "stripped_bytes": os.path.getsize(d + "/app.stripped") if os.path.exists(d + "/app.stripped") else None,
          "startup_wall_s_median": sorted(walls)[len(walls) // 2]}
open(results, "a").write(json.dumps(record) + "\n")
print(json.dumps(record))
PY
done
