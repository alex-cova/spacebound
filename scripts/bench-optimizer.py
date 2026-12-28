#!/usr/bin/env python3
"""Baseline for the optimization IR: build and run fixtures/bench.

Prints one tab-separated line per program and level: clean build seconds,
binary bytes, median run seconds and KB allocated (from the GC log, so only
as exact as the ranges that threads take). Output must match the JVM's.
Arguments after `--` go to `spacebound build`.
"""
import argparse
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "fixtures/bench/build"


def run(command, **kwargs):
    result = subprocess.run([str(c) for c in command], capture_output=True, text=True, **kwargs)
    if result.returncode != 0:
        sys.exit(f"FAIL {' '.join(map(str, command))}\n{result.stdout}{result.stderr}")
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--compiler", type=Path, default=ROOT / ".build/release/spacebound")
    p.add_argument("--jdk", default=os.environ.get("JAVA_HOME"))
    p.add_argument("--runs", type=int, default=7)
    argv = sys.argv[1:]
    extra = argv[argv.index("--") + 1:] if "--" in argv else []
    args = p.parse_args(argv[:argv.index("--")] if "--" in argv else argv)
    if not args.jdk:
        p.error("set JAVA_HOME or pass --jdk")

    classes = OUT / "classes"
    classes.mkdir(parents=True, exist_ok=True)
    sources = sorted((ROOT / "fixtures/bench/src").glob("*.java"))
    run([Path(args.jdk) / "bin/javac", "--release", "21", "-d", classes, *sources])

    print("program\tlevel\tbuild_s\tbinary_bytes\trun_s\tallocated_kb")
    for source in sources:
        name = source.stem
        expected = run([Path(args.jdk) / "bin/java", "-cp", classes, name]).stdout
        for level in ("0", "2"):
            binary = OUT / f"{name}-O{level}"
            start = time.monotonic()
            run([args.compiler, "build", "--no-cache", f"-O{level}", "--jdk", args.jdk,
                 "--main-class", name, "-o", binary, *extra, classes])
            build = time.monotonic() - start
            times = []
            for _ in range(args.runs):
                start = time.monotonic()
                output = run([binary]).stdout
                times.append(time.monotonic() - start)
                if output != expected:
                    sys.exit(f"FAIL {name} -O{level}: {output!r}, JVM {expected!r}")
            log = run([binary], env={**os.environ, "SPACEBOUND_GC_LOG": "1"}).stderr
            allocated = sum(map(int, re.findall(r"(\d+) KB allocated", log)))
            print(f"{name}\t{level}\t{build:.2f}\t{binary.stat().st_size}\t"
                  f"{statistics.median(times):.3f}\t{allocated}", flush=True)


if __name__ == "__main__":
    main()
