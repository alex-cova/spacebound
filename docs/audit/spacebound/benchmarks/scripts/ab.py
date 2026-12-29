#!/usr/bin/env python3
"""Interleaved A/B timing of two Spacebound binaries on one input (--no-cache).

  ab.py --a BIN --b BIN --jdk JDK --main CLASS --input DIR --reps N --out results.jsonl
        [--b-env KEY=VALUE ...] [--extra "-j 18"]
"""
import argparse
import json
import os
import statistics
import subprocess
import time


def build(binary, env, args, out):
    stats = out + ".stats.json"
    cmd = [binary, "build", "--jdk", args.jdk, "--no-cache", "--main-class", args.main, "-o", out,
           "--stats-json", stats] + args.extra.split() + [args.input]
    t0 = time.perf_counter()
    p = subprocess.Popen(cmd, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    _, status, ru = os.wait4(p.pid, 0)
    wall = time.perf_counter() - t0
    s = json.load(open(stats)) if os.path.exists(stats) else {}
    return {"wall_s": wall, "cpu_s": ru.ru_utime + ru.ru_stime, "user_s": ru.ru_utime, "sys_s": ru.ru_stime,
            "exit": os.waitstatus_to_exitcode(status), "seconds": s.get("seconds"),
            "ir_bytes": s.get("ir_bytes_generated")}


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--a", required=True)
    a.add_argument("--b", required=True)
    a.add_argument("--b-env", action="append", default=[])
    a.add_argument("--jdk", required=True)
    a.add_argument("--main", required=True)
    a.add_argument("--input", required=True)
    a.add_argument("--reps", type=int, default=3)
    a.add_argument("--extra", default="")
    a.add_argument("--out", required=True)
    args = a.parse_args()
    env_a = dict(os.environ)
    env_b = dict(os.environ)
    for kv in args.b_env:
        k, v = kv.split("=", 1)
        env_b[k] = v
    work = os.path.dirname(os.path.abspath(args.out))
    res = {"a": [], "b": []}
    for rep in range(args.reps):
        for label, binary, env in (("a", args.a, env_a), ("b", args.b, env_b)):
            r = build(binary, env, args, os.path.join(work, f"ab-{label}"))
            r.update({"label": label, "rep": rep, "input": args.input, "binary": binary})
            res[label].append(r)
            open(args.out, "a").write(json.dumps(r) + "\n")
            s = r["seconds"] or {}
            print(f"{label} rep {rep}: wall {r['wall_s']:.2f} cpu {r['cpu_s']:.1f} modgen {s.get('module_generation', 0):.2f} "
                  f"codegen {s.get('codegen', 0):.2f} clang {s.get('clang', 0):.2f} ir {r['ir_bytes']}", flush=True)
    for label in ("a", "b"):
        rs = res[label]
        def m(f):
            return statistics.median(f(r) for r in rs)
        print(f"{label}: median wall {m(lambda r: r['wall_s']):.2f} cpu {m(lambda r: r['cpu_s']):.1f} "
              f"module_generation {m(lambda r: (r['seconds'] or {}).get('module_generation', 0)):.2f} "
              f"codegen {m(lambda r: (r['seconds'] or {}).get('codegen', 0)):.2f}")


if __name__ == "__main__":
    main()
