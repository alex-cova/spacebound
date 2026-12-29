#!/usr/bin/env python3
"""Compile a directory of captured Spacebound IR modules with different Clang
settings and report tree CPU time, wall time, and object bytes.

The IR is captured with ../../benchmarks/scripts/clangcap (a clang wrapper
that copies every .ll input). Usage:
  clang_levels.py <ll-dir> <out-json> [--jobs 18] [--batch 64] [--configs O0,O1,O2]
"""
import argparse
import glob
import json
import os
import shutil
import subprocess
import tempfile
import time

CONFIGS = {
    "O0": ["-O0", "-ffunction-sections"],
    "O1": ["-O1", "-ffunction-sections"],
    "O2": ["-O2", "-ffunction-sections"],
    "Os": ["-Os", "-ffunction-sections"],
    "Oz": ["-Oz", "-ffunction-sections"],
    "O0-nodbg": ["-O0", "-ffunction-sections", "-g0"],
}


def run(lls, flags, jobs, batch, target):
    work = tempfile.mkdtemp(prefix="clanglv-")
    for f in lls:
        os.symlink(f, os.path.join(work, os.path.basename(f)))
    names = sorted(os.path.basename(f) for f in lls)
    batches = [names[i:i + batch] for i in range(0, len(names), batch)]
    listfile = os.path.join(work, "batches.txt")
    with open(listfile, "w") as fh:
        for b in batches:
            fh.write(" ".join(b) + "\n")
    cmd = ["/bin/sh", "-c",
           f"cat batches.txt | xargs -P {jobs} -L 1 /usr/bin/clang {' '.join(flags)} -c -x ir --target={target}"]
    t0 = time.perf_counter()
    # stderr goes to a file: every module prints a -Woverride-module warning,
    # and a pipe that nobody drains fills up and blocks clang.
    errpath = os.path.join(work, "stderr.txt")
    with open(errpath, "wb") as errfile:
        p = subprocess.Popen(cmd, cwd=work, stdout=subprocess.DEVNULL, stderr=errfile)
        _pid, status, ru = os.wait4(p.pid, 0)
    wall = time.perf_counter() - t0
    err = open(errpath, errors="replace").read()[-2000:]
    objs = glob.glob(os.path.join(work, "*.o"))
    size = sum(os.path.getsize(o) for o in objs)
    text = 0
    # __text size of each object (sum), via size -m is slow; use `size` summary
    out = subprocess.run(["size"] + objs[:4000], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode()
    for line in out.splitlines()[1:]:
        parts = line.split()
        if parts and parts[0].isdigit():
            text += int(parts[0])
    shutil.rmtree(work)
    return {"wall_s": wall, "user_s": ru.ru_utime, "sys_s": ru.ru_stime, "cpu_s": ru.ru_utime + ru.ru_stime,
            "max_rss_bytes": ru.ru_maxrss, "objects": len(objs), "object_bytes": size, "text_bytes": text,
            "status": os.waitstatus_to_exitcode(status), "stderr_tail": err if status else ""}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("lldir")
    p.add_argument("out")
    p.add_argument("--jobs", type=int, default=18)
    p.add_argument("--batch", type=int, default=64)
    p.add_argument("--configs", default="O0,O1,O2")
    p.add_argument("--target", default="arm64-apple-darwin27.3.0")
    a = p.parse_args()
    lls = sorted(glob.glob(os.path.join(os.path.abspath(a.lldir), "*.ll")))
    ir_bytes = sum(os.path.getsize(f) for f in lls)
    results = {"modules": len(lls), "ir_bytes": ir_bytes, "jobs": a.jobs, "batch": a.batch, "configs": {}}
    for c in a.configs.split(","):
        r = run(lls, CONFIGS[c], a.jobs, a.batch, a.target)
        results["configs"][c] = r
        print(f"{c}: cpu {r['cpu_s']:.1f}s wall {r['wall_s']:.1f}s objects {r['objects']} "
              f"bytes {r['object_bytes']} text {r['text_bytes']} status {r['status']}", flush=True)
    json.dump(results, open(a.out, "w"), indent=2)


if __name__ == "__main__":
    main()
