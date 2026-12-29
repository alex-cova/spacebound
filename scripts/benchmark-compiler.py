#!/usr/bin/env python3
"""Run repeatable compiler benchmarks with isolated outputs and caches.

Input artifacts must already be built and pinned. For a body/dependency edit,
supply the replacement and its zero-based input index; the runner stages it at
the same path as the original. Compiler failures are never counted as successful
builds. Run the same matrix for a baseline binary and a candidate binary.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import sys
import time


def copy_input(source, target):
    if target.is_dir():
        shutil.rmtree(target)
    elif target.exists():
        target.unlink()
    target.parent.mkdir(parents=True, exist_ok=True)
    if source.is_dir():
        shutil.copytree(source, target)
    else:
        shutil.copy2(source, target)


def digest_input(path):
    h = hashlib.sha256()
    files = sorted(p for p in path.rglob("*") if p.is_file()) if path.is_dir() else [path]
    for file in files:
        name = str(file.relative_to(path) if path.is_dir() else file.name).encode()
        h.update(len(name).to_bytes(8, "big") + name)
        h.update(file.stat().st_size.to_bytes(8, "big"))
        with file.open("rb") as f:
            for block in iter(lambda: f.read(1024 * 1024), b""):
                h.update(block)
    return h.hexdigest()


def run_case(compiler, inputs, cache, output, case_dir, flags, timeout, uncached=False, execute=False):
    case_dir.mkdir(parents=True)
    stats_path = case_dir / "stats.json"
    command = [str(compiler), "build", *flags, "-o", str(output), "--stats-json", str(stats_path)]
    command += ["--no-cache"] if uncached else ["--cache-dir", str(cache)]
    command += [str(p) for p in inputs]
    # macOS time reports maximum resident set size in bytes.
    timed = ["/usr/bin/time", "-l", *command] if sys.platform == "darwin" else command
    start = time.monotonic()
    try:
        with (case_dir / "stdout.log").open("wb") as stdout, (case_dir / "stderr.log").open("wb") as stderr:
            result = subprocess.run(timed, stdout=stdout, stderr=stderr, timeout=timeout)
            status = result.returncode
    except subprocess.TimeoutExpired:
        status = "timeout"
    elapsed = time.monotonic() - start
    stderr_text = (case_dir / "stderr.log").read_text(errors="replace")
    match = re.search(r"^\s*(\d+)\s+maximum resident set size", stderr_text, re.MULTILINE)
    stats = None
    if stats_path.exists():
        try:
            stats = json.loads(stats_path.read_text())
        except (ValueError, OSError):
            pass
    successful = status == 0 and output.is_file() and isinstance(stats, dict) and stats.get("linked") is True
    value = {"command": command, "status": status, "successful": successful,
             "wall_seconds": elapsed, "peak_rss_bytes": int(match.group(1)) if match else None,
             "stats": stats, "binary_bytes": output.stat().st_size if successful else None}
    if execute and successful:
        try:
            ran = subprocess.run([str(output)], capture_output=True, timeout=timeout)
            stdout = ran.stdout
            stderr = ran.stderr
            value["run"] = {
                "status": ran.returncode,
                "stdout_sha256": hashlib.sha256(stdout).hexdigest(),
                "stdout_bytes": len(stdout),
                "stdout_preview": stdout[:4096].decode("utf-8", "replace"),
                "stderr_preview": stderr[:1024].decode("utf-8", "replace"),
            }
        except subprocess.TimeoutExpired:
            value["run"] = {"status": "timeout"}
    (case_dir / "result.json").write_text(json.dumps(value, indent=2) + "\n")
    return value


def summarize(samples):
    successful = [x for x in samples if x["successful"]]
    values = sorted(x["wall_seconds"] for x in successful)
    def median_stat(key):
        found = []
        for x in successful:
            value = (x.get("stats") or {}).get(key)
            if isinstance(value, (int, float)) and not isinstance(value, bool):
                found.append(value)
        return statistics.median(found) if found else None
    phase_keys = set()
    for x in successful:
        phase_keys.update(((x.get("stats") or {}).get("seconds") or {}).keys())
    phases = {}
    for key in sorted(phase_keys):
        found = []
        for x in successful:
            value = ((x.get("stats") or {}).get("seconds") or {}).get(key)
            if isinstance(value, (int, float)) and not isinstance(value, bool):
                found.append(value)
        phases[key] = statistics.median(found) if found else None
    layers = {}
    for x in successful:
        for name, data in ((x.get("stats") or {}).get("cache_layers") or {}).items():
            layers.setdefault(name, []).append(data)
    layer_summary = {}
    for name, items in sorted(layers.items()):
        hits = [d["hits"] for d in items if isinstance(d.get("hits"), int)]
        misses = [d["misses"] for d in items if isinstance(d.get("misses"), int)]
        layer_summary[name] = {
            "samples": len(items),
            "median_hits": statistics.median(hits) if hits else None,
            "median_misses": statistics.median(misses) if misses else None,
            "hit_or_skipped_samples": sum(1 for d in items if d.get("hit") is True or d.get("skipped") is True),
        }
    output_sizes = sorted(x["binary_bytes"] for x in successful if isinstance(x.get("binary_bytes"), int))
    return {"samples": len(samples), "successful": len(values), "failed": len(samples) - len(values),
            "median_seconds": statistics.median(values) if values else None,
            "p95_seconds": values[max(0, math.ceil(.95 * len(values)) - 1)] if values else None,
            "peak_rss_bytes": max((x["peak_rss_bytes"] or 0 for x in successful), default=0) or None,
            "median_seconds_by_phase": phases,
            "median_modules_regenerated": median_stat("modules_regenerated"),
            "median_modules_reused": median_stat("modules_reused"),
            "median_objects_compiled": median_stat("objects_compiled"),
            "median_stack_objects_placed": median_stat("stack_objects_placed"),
            "median_output_bytes": statistics.median(output_sizes) if output_sizes else None,
            "cache_layers": layer_summary}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--compiler", required=True, type=Path)
    p.add_argument("--input", action="append", type=Path, required=True, help="repeat in original classpath order")
    p.add_argument("--replacement", type=Path, help="optional edited JAR/class directory")
    p.add_argument("--replacement-index", type=int, default=0)
    p.add_argument("--output-dir", required=True, type=Path, help="must not already exist")
    p.add_argument("--runs", type=int, default=10)
    p.add_argument("--timeout", type=int, default=600)
    p.add_argument("--allow-rejected", action="store_true", help="record rejected inventory only; never report successful timings for failures")
    p.add_argument("--execute", action="store_true", help="run each built executable and record its exit status and stdout hash")
    p.add_argument("flags", nargs=argparse.REMAINDER, help="compiler flags after --")
    args = p.parse_args()
    if args.runs < 1 or args.timeout < 1:
        p.error("runs and timeout must be positive")
    flags = args.flags[1:] if args.flags and args.flags[0] == "--" else args.flags
    reserved = {"-o", "--output", "--stats-json", "--cache-dir", "--no-cache"}
    if any(x.split("=", 1)[0] in reserved or (x.startswith("-o") and not x.startswith("--")) for x in flags):
        p.error("output, cache and stats flags are managed by the runner")
    compiler = args.compiler.resolve(strict=True)
    sources = [x.resolve(strict=True) for x in args.input]
    edited = args.replacement.resolve(strict=True) if args.replacement else None
    if edited and (not 0 <= args.replacement_index < len(sources)
                   or edited.is_dir() != sources[args.replacement_index].is_dir()):
        p.error("replacement must match the indexed input's type")
    out = args.output_dir.resolve()
    out.mkdir(parents=True, exist_ok=False)
    version = subprocess.run([str(compiler), "version"], capture_output=True, text=True, timeout=30, check=True)
    provenance = {"compiler": str(compiler), "sha256": digest_input(compiler),
                  "version": version.stdout.strip(), "platform": dict(zip(("sysname", "nodename", "release", "version", "machine"), os.uname())),
                  "flags": flags, "inputs": [{"path": str(x), "sha256": digest_input(x)} for x in sources],
                  "replacement": {"index": args.replacement_index, "path": str(edited),
                                  "sha256": digest_input(edited)} if edited else None}
    (out / "provenance.json").write_text(json.dumps(provenance, indent=2) + "\n")
    matrix = {}
    for i in range(args.runs):
        run = out / f"run-{i + 1:03}"
        staged = [run / "inputs" / str(j) / x.name for j, x in enumerate(sources)]
        for source, target in zip(sources, staged):
            copy_input(source, target)
        cache = run / "cache"
        executable = run / "app"
        def sample(name, output=executable, uncached=False):
            result = run_case(compiler, staged, cache, output, run / name, flags, args.timeout, uncached, args.execute)
            matrix.setdefault(name, []).append(result)
            print(f"{i + 1}/{args.runs} {name}: {result['status']}, {result['wall_seconds']:.3f}s", flush=True)
            return result["successful"]
        cold = sample("cold")
        if cold:
            sample("unchanged")
            sample("alternate-output", run / "app-alt")
            if edited:
                copy_input(edited, staged[args.replacement_index])
                sample("edited-input")
                copy_input(sources[args.replacement_index], staged[args.replacement_index])
                sample("reverted-input")
            sample("no-cache", run / "app-nocache", uncached=True)
        elif not args.allow_rejected:
            print("cold build did not link; continuing would benchmark failures, not successful compilation", file=sys.stderr)
            break
    summary = {name: summarize(samples) for name, samples in matrix.items()}
    if args.execute:
        for name, samples in matrix.items():
            outputs = []
            for x in samples:
                run_info = x.get("run")
                if isinstance(run_info, dict):
                    outputs.append(run_info.get("stdout_sha256"))
            summary[name]["run_statuses"] = sorted({
                (x.get("run") or {}).get("status") for x in samples if isinstance(x.get("run"), dict)
            }, key=str)
            summary[name]["distinct_stdout_hashes"] = len(set(outputs))
            summary[name]["stderr_nonempty"] = any(
                (x.get("run") or {}).get("stderr_preview") for x in samples if isinstance(x.get("run"), dict))
    (out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))
    return 0 if args.allow_rejected or all(x["successful"] == args.runs for x in summary.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
