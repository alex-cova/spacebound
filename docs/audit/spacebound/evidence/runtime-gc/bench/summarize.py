#!/usr/bin/env python3
"""Summarize GC logs and /usr/bin/time -l output in raw/.

    summarize.py RAWDIR

For each file that holds Spacebound GC lines (SPACEBOUND_GC_LOG=1, on stderr)
or HotSpot -Xlog:gc pause lines: count of collections by kind, pause
median/p95/max/total in ms, largest live size, and the peak RSS that
/usr/bin/time -l (macOS) or GNU time -v (Linux) printed in the same file.
Prints one line per file.
"""
import glob
import os
import re
import statistics
import sys

raw = sys.argv[1]
sb = re.compile(r"spacebound: gc (\d+): (young|full), (\d+) KB allocated, (\d+) KB live, (\d+) moved, ([\d.]+) ms")
hs = re.compile(r"\[gc\s*\] GC\(\d+\) (Pause [^0-9]*?)\s+(\d+)M->(\d+)M\((\d+)M\) ([\d.]+)ms")
rss = re.compile(r"(\d+)\s+maximum resident set size")
rss_kb = re.compile(r"Maximum resident set size \(kbytes\): (\d+)")  # GNU time -v


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(p / 100.0 * (len(xs) - 1))))]


for path in sorted(glob.glob(os.path.join(raw, "*"))):
    if os.path.isdir(path):
        continue
    try:
        text = open(path, errors="replace").read()
    except OSError:
        continue
    pauses, kinds, live, moved = [], [], [], 0
    for m in sb.finditer(text):
        kinds.append(m.group(2))
        live.append(int(m.group(4)))
        moved += int(m.group(5))
        pauses.append(float(m.group(6)))
    for m in hs.finditer(text):
        kinds.append(m.group(1).strip())
        live.append(int(m.group(3)) * 1024)
        pauses.append(float(m.group(5)))
    r = rss.search(text)
    peak = int(r.group(1)) if r else None
    if not r:
        r = rss_kb.search(text)
        peak = int(r.group(1)) * 1024 if r else None
    if not pauses and not r:
        continue
    out = [os.path.basename(path)]
    if pauses:
        counts = {}
        for k in kinds:
            counts[k] = counts.get(k, 0) + 1
        out.append("gcs=%d %s" % (len(pauses), " ".join("%s=%d" % (k.replace(" ", "_"), v) for k, v in counts.items())))
        out.append("pause_ms median=%.3f p95=%.3f max=%.3f total=%.1f" % (
            statistics.median(pauses), pct(pauses, 95), max(pauses), sum(pauses)))
        out.append("max_live_MB=%.1f" % (max(live) / 1024.0))
        if moved:
            out.append("objects_moved=%d" % moved)
    if r:
        out.append("peak_rss_MB=%.1f" % (peak / 1048576.0))
    print(" ".join(out))
