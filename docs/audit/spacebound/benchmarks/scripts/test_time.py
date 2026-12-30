#!/usr/bin/env python3
"""Summarise a timed test run (see benchmarks/README.md, "Test run timing").

  test_time.py RUNDIR [--markdown]

RUNDIR holds steps.jsonl (wall time of each step), spacebound.jsonl (one line
per compiler invocation) and tools.jsonl (swift, java, javac and jar calls).
Sums of parallel work can exceed a step's wall time.
"""
import collections
import json
import sys
from pathlib import Path


def lines(path):
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]


def step_of(record, steps):
    for step in steps:
        if step["start"] <= record["started"] <= step["start"] + step["wall"]:
            return step["step"]
    return "?"


def main():
    run = Path(sys.argv[1])
    steps = lines(run / "steps.jsonl")
    builds = lines(run / "spacebound.jsonl")
    tools = lines(run / "tools.jsonl")
    table = collections.OrderedDict((s["step"], collections.Counter()) for s in steps)
    stages = collections.Counter()
    for b in builds:
        t = table.setdefault(step_of(b, steps), collections.Counter())
        stats = b.get("stats") or {}
        seconds = stats.get("seconds") or {}
        if not isinstance(seconds, dict):  # `pack create` reports one total
            seconds = {"total": seconds}
        t["builds"] += 1
        t["build_wall"] += b["wall"]
        t["cpu_self"] += b["cpu_self"]
        t["cpu_children"] += b["cpu_children"]
        for key, value in seconds.items():
            if isinstance(value, float) and not key.startswith("layout_"):
                stages[key] += value
        t["objects"] += (stats.get("cache") or {}).get("misses", 0)
        t["hits"] += (stats.get("cache") or {}).get("hits", 0)
        # The runtime is one translation unit of about 50,000 lines.
        t["runtime_compiles"] += seconds.get("clang_support_sum", 0) > 1.0
    for record in tools:
        t = table.setdefault(record["step"], collections.Counter())
        kind = "swift" if record["tool"] == "swift" else "jvm"
        t[kind] += float(record["end"]) - float(record["start"])
        t[kind + "_calls"] += 1
    header = ("step", "wall s", "builds", "build s", "swift s", "java+javac s",
              "compiler cpu s", "clang+ld cpu s", "runtime compiles", "ok", "FAIL", "exit")
    rows = []
    totals = collections.Counter()
    for step in steps:
        t = table[step["step"]]
        row = (step["step"], step["wall"], t["builds"], t["build_wall"], t["swift"], t["jvm"],
               t["cpu_self"], t["cpu_children"], t["runtime_compiles"], step["ok"], step["fail"], step["status"])
        rows.append(row)
        for name, value in zip(header[1:11], row[1:11]):
            totals[name] += value
    rows.append(("**total**",) + tuple(totals[n] for n in header[1:11]) + ("",))

    def cell(v):
        return "%.0f" % v if isinstance(v, float) else str(v)

    print("| " + " | ".join(header) + " |")
    print("|" + "---|" * len(header))
    for row in sorted(rows[:-1], key=lambda r: -r[1]) + rows[-1:]:
        print("| " + " | ".join(cell(v) for v in row) + " |")
    print()
    print("Compiler stage seconds summed over all %d invocations:" % len(builds))
    print()
    print("| stage | seconds |")
    print("|---|---|")
    for key, value in stages.most_common():
        print("| %s | %.0f |" % (key, value))


if __name__ == "__main__":
    main()
