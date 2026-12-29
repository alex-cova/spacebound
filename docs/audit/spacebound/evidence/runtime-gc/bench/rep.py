#!/usr/bin/env python3
"""Run a benchmark command N times and summarize the numeric key=value fields
it prints on stdout (median/min/max per key and per line prefix).

    rep.py N LABEL OUTFILE cmd [args...]

Every run's stdout is appended to OUTFILE with a "## run i" separator, and a
summary block is appended at the end and printed. A line such as
"mode=escape16 n=100 ns_per_alloc=5.4" is grouped by its non-numeric fields
(mode=escape16), so programs that print several cases per run summarize each.
Environment variables are passed through unchanged.
"""
import re
import statistics
import subprocess
import sys

n = int(sys.argv[1])
label = sys.argv[2]
out = sys.argv[3]
cmd = sys.argv[4:]
values = {}
order = []
with open(out, "a") as f:
    f.write(f"# {label}: {' '.join(cmd)} x{n}\n")
    for i in range(n):
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        f.write(f"## run {i} exit={p.returncode}\n{p.stdout}")
        if p.returncode != 0:
            f.write(f"## stderr\n{p.stderr[-2000:]}\n")
        for line in p.stdout.splitlines():
            pairs = re.findall(r"(\w+)=([^\s]+)", line)
            if not pairs:
                continue
            key = " ".join(f"{k}={v}" for k, v in pairs if not re.fullmatch(r"-?[\d.]+(e[-+]?\d+)?", v))
            for k, v in pairs:
                if re.fullmatch(r"-?[\d.]+(e[-+]?\d+)?", v):
                    group = (key, k)
                    if group not in values:
                        values[group] = []
                        order.append(group)
                    values[group].append(float(v))
    lines = []
    for group in order:
        key, k = group
        xs = values[group]
        if k in ("n", "checksum", "threads", "depth", "count", "iters", "N"):
            continue
        lines.append(
            f"SUMMARY {label} {key} {k}: runs={len(xs)} median={statistics.median(xs):.4g} "
            f"min={min(xs):.4g} max={max(xs):.4g}"
        )
    f.write("\n".join(lines) + "\n")
print("\n".join(lines))
