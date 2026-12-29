#!/usr/bin/env bash
# Go reference builds for the `hello` and `classes` shapes (see gengo.py).
# Cold = empty GOCACHE; warm = same GOCACHE, `go build` again after touching
# nothing; edit = one function body changed in the middle package.
#   go_compare.sh <work-dir> <results.jsonl> [sizes...]
set -eu
W=${1:?work}; OUT=${2:?results}; shift 2
SIZES=${*:-1 100 1000 10000}
HERE=$(cd "$(dirname "$0")" && pwd)
GEN="$HERE/../generators/gengo.py"
mkdir -p "$W"
measure() { # label dir cache
  local label=$1 dir=$2 cache=$3
  python3 - "$label" "$dir" "$cache" "$OUT" <<'EOF'
import json, os, subprocess, sys, time
label, d, cache, out = sys.argv[1:5]
env = dict(os.environ, GOCACHE=cache, GOFLAGS="-trimpath", CGO_ENABLED="0")
t0 = time.perf_counter()
p = subprocess.Popen(["go", "build", "-o", "app", "."], cwd=d, env=env)
_, status, ru = os.wait4(p.pid, 0)
wall = time.perf_counter() - t0
size = os.path.getsize(os.path.join(d, "app")) if os.path.exists(os.path.join(d, "app")) else None
run = subprocess.run([os.path.join(d, "app")], stdout=subprocess.PIPE, text=True).stdout.strip() if size else ""
rec = {"tool": "go", "label": label, "dir": d, "wall_s": wall, "cpu_s": ru.ru_utime + ru.ru_stime,
       "tree_max_rss_bytes": ru.ru_maxrss, "exit": os.waitstatus_to_exitcode(status), "binary_bytes": size,
       "stdout": run[-80:], "go": subprocess.run(["go", "version"], stdout=subprocess.PIPE, text=True).stdout.strip()}
open(out, "a").write(json.dumps(rec) + "\n")
print(f"{label}: wall {wall:.3f}s cpu {rec['cpu_s']:.2f}s rss {ru.ru_maxrss/1e6:.0f}MB size {size} out {run[-40:]}")
EOF
}
for n in $SIZES; do
  if [ "$n" = 1 ]; then kind=hello; else kind=classes; fi
  d="$W/go-$kind-$n"
  rm -rf "$d"; python3 "$GEN" $kind "$d" --n "$n"
  for rep in 1 2 3; do
    cache="$W/gocache-$n-$rep"; rm -rf "$cache"
    rm -f "$d/app"; measure "go $kind $n cold" "$d" "$cache"
    rm -f "$d/app"; measure "go $kind $n warm" "$d" "$cache"
    if [ "$kind" = classes ]; then
      k=$((n / 2)); f="$d/p$((k / 1000))/c$k.go"
      cp "$f" "$f.orig"; sed -i '' 's/s += (j \* 31) ^ c.a/s += (j * 37) ^ c.a/' "$f"
      rm -f "$d/app"; measure "go $kind $n edit:body" "$d" "$cache"
      mv "$f.orig" "$f"
    fi
    rm -rf "$cache"
  done
done
