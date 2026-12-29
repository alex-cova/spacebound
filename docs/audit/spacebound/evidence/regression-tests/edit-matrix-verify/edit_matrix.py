#!/usr/bin/env python3
"""CACHE-001 acceptance check over the benchmark edit matrix.

For every prepared edit of a `classes` workload (see benchmarks/scripts/bench.py),
starting from the same warm cache each time:

  normal  an incremental build; its program must print what the JVM prints.
          Records modules regenerated/reused and the miss reasons.
  verify  the same build with --verify-module-index, which regenerates every
          module and fails if an object that the index would reuse differs
          from the one generated now (a stale reuse).

Usage:
  edit_matrix.py --sb <spacebound> --jdk <JAVA_HOME> --workload <dir> \
      --label <name> --out <results.jsonl> [--edits body,api,...]

Exit status 0 when every build succeeds, every output matches the JVM and
every verify build passes.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

EDITS = ["body", "private", "constant", "clinit", "classimpl", "api", "interface", "superclass"]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--sb", required=True)
    p.add_argument("--jdk", required=True)
    p.add_argument("--workload", required=True)
    p.add_argument("--label", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--edits", default=",".join(EDITS))
    p.add_argument("--scratch", default=os.environ.get("TMPDIR", "/tmp"))
    args = p.parse_args()

    w = json.load(open(os.path.join(args.workload, "workload.json")))
    work = tempfile.mkdtemp(prefix="sb-editmatrix-", dir=args.scratch)
    failures = 0

    def build(inputs, cache, binary, extra):
        stats = binary + ".stats.json"
        cmd = [args.sb, "build", "--jdk", args.jdk, "--main-class", w["main"], "-o", binary,
               "--stats-json", stats, "--cache-dir", cache] + extra + [inputs]
        started = time.monotonic()
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        wall = time.monotonic() - started
        st = json.load(open(stats)) if r.returncode == 0 and os.path.exists(stats) else {}
        return r.returncode, r.stdout.decode(errors="replace")[-1500:], st, wall

    def run(binary):
        r = subprocess.run([binary], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
        return r.returncode, r.stdout.decode(errors="replace").strip()

    def record(rec):
        with open(args.out, "a") as f:
            f.write(json.dumps(rec, sort_keys=True) + "\n")
        print(json.dumps({k: rec[k] for k in ("label", "edit", "mode", "exit", "output_ok",
                                              "modules_regenerated", "modules_reused", "wall_s")}))

    try:
        warm = os.path.join(work, "cache-warm")
        binary = os.path.join(work, "app-base")
        rc, log, st, wall = build(w["inputs"][0], warm, binary, [])
        out_ok = rc == 0 and run(binary) == (0, w["java_out"])
        record({"label": args.label, "edit": "cold", "mode": "normal", "exit": rc, "output_ok": out_ok,
                "modules_regenerated": st.get("modules_regenerated"), "modules_reused": st.get("modules_reused"),
                "miss_reasons": st.get("module_miss_reasons"), "wall_s": round(wall, 3),
                "log": log if rc else ""})
        if rc != 0 or not out_ok:
            return 1
        for edit in args.edits.split(","):
            meta = json.load(open(os.path.join(args.workload, f"edit-{edit}.json")))
            for mode in ("normal", "verify"):
                cache = os.path.join(work, f"cache-{edit}-{mode}")
                subprocess.run(["cp", "-c", "-R", warm, cache], check=True)
                binary = os.path.join(work, f"app-{edit}-{mode}")
                extra = ["--verify-module-index"] if mode == "verify" else []
                rc, log, st, wall = build(meta["dir"], cache, binary, extra)
                out_ok = rc == 0 and run(binary) == (0, meta["java_out"])
                if rc != 0 or not out_ok:
                    failures += 1
                record({"label": args.label, "edit": edit, "mode": mode, "exit": rc, "output_ok": out_ok,
                        "modules_regenerated": st.get("modules_regenerated"),
                        "modules_reused": st.get("modules_reused"),
                        "miss_reasons": st.get("module_miss_reasons"), "wall_s": round(wall, 3),
                        "log": log if rc else ""})
                shutil.rmtree(cache, ignore_errors=True)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
