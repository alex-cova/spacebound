#!/usr/bin/env python3
"""Runtime benchmarks of compiled programs against HotSpot.

Builds each program once per variant with `--release --no-cache`, then runs the
variants and the JVM in turns and reports the medians. A variant is a name and
the flags it adds to `spacebound build`:

    scripts/bench-runtime.py --variant base= --variant counted=--java-ir

The programs check themselves: a checksum or an output that differs from the
JVM's ends the run. `--json` keeps the whole report.
"""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import statistics
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
AUDIT = ROOT / "docs/audit/spacebound/evidence/runtime-gc/bench"
BENCH = ROOT / "fixtures/bench/src"

# name -> (source, runs as (case, arguments))
PROGRAMS = {
    "Calls": (AUDIT / "Calls.java", [("", ["50000000"])]),
    "AllocLoop": (AUDIT / "AllocLoop.java", [(m, ["100000000", m]) for m in ("escape16", "escape24", "local")]),
    "LiveSet": (AUDIT / "LiveSet.java", [("", ["1000000", "100000000"])]),
    "StringOps": (AUDIT / "StringOps.java", [("", ["20000"])]),
    **{name: (BENCH / f"{name}.java", [("", [])]) for name in
       ("BenchBoxing", "BenchBuilders", "BenchCalls", "BenchIterators", "BenchRecords")},
}
# Values of a program's output that are not a measurement.
NOT_MEASURED = {"n", "checksum", "entries", "allocs_per_sec"}
TIMING = re.compile(r"^(ns_|allocs_per|build_ms|churn_ms|used_after)")


def run(command, env=None):
    """The command's status, output, wall seconds and peak RSS in bytes."""
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        start = time.monotonic()
        process = subprocess.Popen([str(c) for c in command], stdout=out, stderr=err, env=env)
        _, status, usage = os.wait4(process.pid, 0)
        seconds = time.monotonic() - start
        process.returncode = os.waitstatus_to_exitcode(status)
        out.seek(0), err.seek(0)
        stdout, stderr = out.read().decode(errors="replace"), err.read().decode(errors="replace")
    if process.returncode != 0:
        sys.exit(f"FAIL {' '.join(map(str, command))}\n{stdout}{stderr}")
    # ru_maxrss is in bytes on macOS and in KiB on Linux.
    peak = usage.ru_maxrss * (1 if platform.system() == "Darwin" else 1024)
    return stdout, stderr, seconds, peak


def measurements(output):
    """`key=value` numbers of the output, each under the words of its line."""
    found = {}
    for line in output.splitlines():
        pairs = re.findall(r"(\w+)=(\S+)", line)
        labels = " ".join(v for _, v in pairs if not re.fullmatch(r"-?[\d.]+|true|false", v))
        for key, value in pairs:
            if key not in NOT_MEASURED and re.fullmatch(r"-?[\d.]+", value):
                found[f"{labels} {key}".strip()] = float(value)
    return found


def answers(output):
    """What must be the same as on the JVM: the output without its timings."""
    if "=" not in output:
        return output
    return [[(k, v) for k, v in re.findall(r"(\w+)=(\S+)", line) if not TIMING.match(k)]
            for line in output.splitlines()]


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--compiler", type=Path, default=ROOT / ".build/release/spacebound")
    p.add_argument("--jdk", default=os.environ.get("JAVA_HOME"))
    p.add_argument("--runs", type=int, default=7)
    p.add_argument("--variant", action="append", default=[], metavar="NAME=FLAGS")
    p.add_argument("--only", action="append", choices=sorted(PROGRAMS), help="run only this program")
    p.add_argument("--out", type=Path, default=ROOT / ".build/bench-runtime")
    p.add_argument("--json", type=Path)
    args = p.parse_args()
    if not args.jdk:
        p.error("set JAVA_HOME or pass --jdk")
    variants = dict(v.split("=", 1) for v in args.variant) or {"base": ""}
    java = Path(args.jdk) / "bin/java"

    report = {
        "machine": {
            "system": platform.platform(),
            "cpus": os.cpu_count(),
            "jdk": subprocess.run([str(java), "-version"], capture_output=True, text=True).stderr.splitlines()[0],
        },
        "runs": args.runs,
        "variants": variants,
        "programs": {},
    }
    for name in args.only or PROGRAMS:
        source, cases = PROGRAMS[name]
        classes = args.out / name / "classes"
        classes.mkdir(parents=True, exist_ok=True)
        run([Path(args.jdk) / "bin/javac", "--release", "21", "-d", classes, source])
        entry = report["programs"][name] = {"builds": {}, "cases": {}}
        for variant, flags in variants.items():
            binary = args.out / name / variant
            _, _, seconds, peak = run([args.compiler, "build", "--release", "--no-cache", "--jdk", args.jdk,
                                       "--main-class", name, "-o", binary, *flags.split(), classes])
            entry["builds"][variant] = {
                "build_s": round(seconds, 2), "binary_bytes": binary.stat().st_size, "build_peak_rss_mb": peak >> 20}
        for case, arguments in cases:
            samples = {v: [] for v in [*variants, "jvm"]}
            load = os.getloadavg()[0]
            expected = None
            for _ in range(args.runs):
                for variant in samples:
                    command = ([java, "-cp", classes, name] if variant == "jvm" else [args.out / name / variant])
                    output, _, seconds, peak = run([*command, *arguments])
                    expected = expected if expected is not None else answers(output)
                    if answers(output) != expected:
                        sys.exit(f"FAIL {name} {case} {variant}: output differs\n{output}")
                    samples[variant].append(
                        {"wall_s": seconds, "peak_rss_mb": peak / 1048576, **measurements(output)})
            result = {"load_before": round(load, 2), "median": {}}
            for variant, runs in samples.items():
                result["median"][variant] = {
                    key: round(statistics.median(r[key] for r in runs), 3) for key in runs[0]}
            # The collector's log, from a run of its own: it costs time.
            for variant in variants:
                _, log, _, _ = run([args.out / name / variant, *arguments],
                                   env={**os.environ, "SPACEBOUND_GC_LOG": "1"})
                result["median"][variant]["collections"] = len(re.findall(r"spacebound: gc \d+:", log))
                result["median"][variant]["allocated_mb"] = sum(
                    map(int, re.findall(r"(\d+) KB allocated", log))) >> 10
            entry["cases"][case or name] = result
            for variant, values in result["median"].items():
                print(f"{name} {case or '-'} {variant} " + " ".join(
                    f"{k.replace(' ', ':')}={v}" for k, v in values.items()), flush=True)
        for variant, build in entry["builds"].items():
            print(f"{name} build {variant} " + " ".join(f"{k}={v}" for k, v in build.items()), flush=True)
    if args.json:
        args.json.write_text(json.dumps(report, indent=1) + "\n")


if __name__ == "__main__":
    main()
