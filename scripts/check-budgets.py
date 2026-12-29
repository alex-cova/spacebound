#!/usr/bin/env python3
"""Check compile-time and executable-size budgets from scripts/budgets.json."""
import glob
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def fail(message):
    print(f"FAIL {message}")
    return 1


def run(command, log_prefix, timeout=600):
    start = time.monotonic()
    result = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
    elapsed = time.monotonic() - start
    if result.returncode != 0:
        print(f"{log_prefix} command failed: {' '.join(command)}", file=sys.stderr)
        print(result.stdout[-4000:], file=sys.stderr)
        print(result.stderr[-4000:], file=sys.stderr)
        raise RuntimeError(f"{log_prefix} failed with exit {result.returncode}")
    return elapsed


def compile_fixture(spacebound, work, case, java_home):
    classes = work / f"classes-{case['name']}"
    classes.mkdir(parents=True)
    sources = sorted(glob.glob(str(ROOT / case["fixture"] / "*.java")))
    if not sources:
        raise RuntimeError(f"no Java sources in {case['fixture']}")
    candidate = Path(java_home) / "bin/javac"
    javac = str(candidate) if candidate.is_file() else shutil.which("javac")
    if not javac:
        raise RuntimeError("javac is not on PATH")
    run([javac, "--release", str(case["release"]), "-d", str(classes), *sources], "javac")
    return classes


def build_command(spacebound, case, classes, output, cache, java_home):
    command = [
        str(spacebound), "build",
        "--main-class", case["main_class"],
        "-o", str(output),
        "--cache-dir", str(cache),
    ]
    if case.get("default_jdk", False):
        command += ["--jdk", str(java_home)]
    else:
        command += ["--no-default-jdk"]
    command += case.get("flags", []) + [str(classes)]
    return command


def check_compile(spacebound, work, case, java_home, results):
    classes = compile_fixture(spacebound, work, case, java_home)
    name = case["name"]
    repeats = int(case.get("repeats", 1))
    if name.endswith("warm-noop"):
        cache = work / f"cache-{name}"
        output = work / f"out-{name}"
        command = build_command(spacebound, case, classes, output, cache, java_home)
        run(command, name)  # prime the cache
        times = []
        for _ in range(repeats):
            times.append(run(command, name))
    else:
        times = []
        for index in range(repeats):
            cache = work / f"cache-{name}-{index}"
            output = work / f"out-{name}-{index}"
            command = build_command(spacebound, case, classes, output, cache, java_home)
            times.append(run(command, name))
    actual = statistics.median(times)
    budget = float(case["budget_seconds"])
    results["compile"].append({
        "name": name, "actual_seconds": round(actual, 3),
        "runs_seconds": [round(t, 3) for t in times],
        "budget_seconds": budget, "ok": actual <= budget,
    })
    status = "ok" if actual <= budget else "FAIL"
    print(f"{status} compile {name}: median {actual:.3f}s, budget {budget:.3f}s")


def check_size(spacebound, work, case, java_home, results):
    classes = compile_fixture(spacebound, work, case, java_home)
    name = case["name"]
    cache = work / f"cache-{name}"
    output = work / f"out-{name}"
    command = build_command(spacebound, case, classes, output, cache, java_home)
    run(command, name)
    actual = output.stat().st_size
    budget = int(case["budget_bytes"])
    results["binary_size"].append({
        "name": name, "actual_bytes": actual, "budget_bytes": budget,
        "ok": actual <= budget,
    })
    status = "ok" if actual <= budget else "FAIL"
    print(f"{status} size {name}: {actual} bytes, budget {budget} bytes")


def main():
    config = json.loads((ROOT / "scripts/budgets.json").read_text())
    spacebound = Path(os.environ.get("SPACEBOUND", ROOT / ".build/release/spacebound"))
    if not spacebound.is_file() or not os.access(spacebound, os.X_OK):
        return fail(f"missing compiler: {spacebound}")
    java_home = os.environ.get("JAVA_HOME")
    if not java_home or not (Path(java_home) / "jmods/java.base.jmod").is_file():
        return fail(f"JAVA_HOME must point at a JDK with jmods: {java_home!r}")

    results = {"compile": [], "binary_size": []}
    failed = 0
    with tempfile.TemporaryDirectory(prefix="spacebound-budgets-") as directory:
        work = Path(directory)
        for case in config.get("compile", []):
            try:
                check_compile(spacebound, work, case, java_home, results)
            except Exception as error:
                failed += 1
                print(f"FAIL compile {case['name']}: {error}")
        for case in config.get("binary_size", []):
            try:
                check_size(spacebound, work, case, java_home, results)
            except Exception as error:
                failed += 1
                print(f"FAIL size {case['name']}: {error}")

    for group in results.values():
        for row in group:
            if not row["ok"]:
                failed += 1
    output = os.environ.get("SPACEBOUND_BUDGET_RESULTS")
    if output:
        Path(output).write_text(json.dumps({"provenance": config.get("provenance"), **results}, indent=2) + "\n")
    if failed:
        print(f"BUDGET FAILED ({failed} failures)")
        return 1
    print("BUDGET PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
