#!/usr/bin/env python3
"""What checking cached objects costs: a body edit of a `classes` workload,
which fetches every other object, timed for two compilers.

Usage: fetch_cost.py --jdk <JAVA_HOME> --workload <dir> --reps N name=<spacebound> ...
Each rep starts from a fresh copy of one warm cache per compiler.
"""
import argparse
import json
import os
import shutil
import statistics
import subprocess
import tempfile
import time


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--jdk", required=True)
    p.add_argument("--workload", required=True)
    p.add_argument("--reps", type=int, default=3)
    p.add_argument("--scratch", default=os.environ.get("TMPDIR", "/tmp"))
    p.add_argument("compilers", nargs="+")
    args = p.parse_args()
    w = json.load(open(os.path.join(args.workload, "workload.json")))
    edit = json.load(open(os.path.join(args.workload, "edit-body.json")))
    work = tempfile.mkdtemp(prefix="sb-fetchcost-", dir=args.scratch)
    try:
        for spec in args.compilers:
            name, sb = spec.split("=", 1)

            def build(inputs, cache, out):
                cmd = [sb, "build", "--jdk", args.jdk, "--main-class", w["main"], "-o", out,
                       "--stats-json", out + ".json", "--cache-dir", cache, inputs]
                started = time.monotonic()
                subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return time.monotonic() - started, json.load(open(out + ".json"))

            warm = os.path.join(work, f"warm-{name}")
            build(w["inputs"][0], warm, os.path.join(work, f"base-{name}"))
            times = []
            for rep in range(args.reps):
                cache = os.path.join(work, f"cache-{name}-{rep}")
                subprocess.run(["cp", "-c", "-R", warm, cache], check=True)
                seconds, stats = build(edit["dir"], cache, os.path.join(work, f"app-{name}-{rep}"))
                times.append(seconds)
                shutil.rmtree(cache)
            print(json.dumps({"compiler": name, "reps": args.reps, "median_s": round(statistics.median(times), 3),
                              "all_s": [round(t, 3) for t in times], "modules_reused": stats.get("modules_reused")}))
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
