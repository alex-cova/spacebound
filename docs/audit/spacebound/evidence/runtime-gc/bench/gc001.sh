#!/bin/zsh
# GC-001: a collection threshold that grows with the live heap, against the
# fixed 32 MiB. Runs LiveSet (a live map, changed or not while garbage is
# made) and AllocLoop (almost nothing survives) built by two compilers, and
# prints wall time, collections, pause medians and peak RSS.
#
# Usage: gc001.sh <dir with liveset-old, liveset-new, allocloop-old, allocloop-new> [runs]
set -eu
W=${1:?usage: gc001.sh <dir> [runs]}
RUNS=${2:-3}
summary() { # label stderr-of-time-l
    python3 - "$@" <<'EOF'
import re, statistics, sys
label, path = sys.argv[1], sys.argv[2]
text = open(path).read()
young = [float(x) for x in re.findall(r': young, .*?([0-9.]+) ms', text)]
full = [float(x) for x in re.findall(r': full, .*?([0-9.]+) ms', text)]
real = re.search(r'([0-9.]+) real', text)
rss = re.search(r'(\d+)\s+maximum resident set size', text)
gc_ms = sum(young) + sum(full)
med = lambda v: f"{statistics.median(v):.2f}" if v else "-"
print(f"{label:28} wall {float(real.group(1)):6.2f} s  young {len(young):4d} median {med(young):>6} ms"
      f"  full {len(full):3d} median {med(full):>6} ms  gc total {gc_ms/1000:6.2f} s"
      f"  rss {int(rss.group(1)) / 2**20:7.1f} MiB")
EOF
}
for i in $(seq $RUNS); do
    for name in old new; do
        for args in "1000000 100000000" "1000000 100000000 static" "5000000 100000000"; do
            SPACEBOUND_GC_LOG=1 /usr/bin/time -l $W/liveset-$name ${=args} > /dev/null 2> $W/run.err
            summary "liveset-$name ${args// /,}" $W/run.err
        done
        SPACEBOUND_GC_LOG=1 /usr/bin/time -l $W/allocloop-$name 100000000 escape24 > /dev/null 2> $W/run.err
        summary "allocloop-$name escape24" $W/run.err
    done
done
