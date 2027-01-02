#!/usr/bin/env python3
"""The Spring Boot application of fixtures/boot under load, native and on HotSpot.

Builds the application once per variant with `--release --no-cache`, then starts
the variants and the JVM in turns, warms each up, and measures a GET and a POST
endpoint with ApacheBench. A variant is a name and the flags it adds:

    scripts/bench-boot.py --variant off= --variant on=--inline-alloc

A word of the flags of the form NAME=value is an environment variable for the
program instead, so two variants can run the same build:

    scripts/bench-boot.py --variant off= --variant fast=SPACEBOUND_GC_FAST_SAFE=1

Each round measures every number of connections of `--concurrency`. Latencies
are `ab`'s, and CPU utilization is the server's CPU time over the time the
requests took, in processors. One more run of each variant, with
`SPACEBOUND_GC_LOCK_STATS=1` and `SPACEBOUND_GC_LOG=1`, reports the collector's
lock and pauses; it is not timed.

Needs `ab` and, unless the jar of fixtures/boot is there, Maven. The client runs
on the same machine, so the throughput includes what it costs.
"""
import argparse
import json
import os
from pathlib import Path
import re
import signal
import statistics
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
ORDER = b'{"customer":"Ada","items":["bread","tea"]}'


def cpu_seconds_and_rss(pid):
    text = subprocess.run(["ps", "-o", "time=,rss=", "-p", str(pid)], capture_output=True, text=True).stdout
    clock, rss = text.split()
    seconds = sum(float(part) * 60 ** i for i, part in enumerate(reversed(re.split("[:-]", clock))))
    return seconds, int(rss) / 1024


resets = []  # loads that were tried again


class LoadFailed(Exception):
    pass


def load(url, count, connections, body):
    """Requests per second and the latencies in ms of `count` requests."""
    with tempfile.TemporaryDirectory() as directory:
        table = Path(directory) / "percentiles.csv"
        command = ["ab", "-q", "-k", "-l", "-s", "60", "-n", str(count), "-c", str(connections), "-e", str(table)]
        if body:
            command += ["-p", str(body), "-T", "application/json"]
        for attempt in range(5):
            result = subprocess.run([*command, url], capture_output=True, text=True)
            # More connections at once than the system queues (`somaxconn`)
            # can reset one of them. That is tried again and counted.
            if "Connection reset by peer" not in result.stderr or attempt == 4:
                break
            resets.append(url)
            time.sleep(1)
        wrong = re.search(r"Failed requests:\s+[1-9]", result.stdout)
        # Every answer of the POST is 201, which `ab` calls "Non-2xx" only if it is not.
        if result.returncode != 0 or wrong or "Non-2xx" in result.stdout:
            raise LoadFailed(f"FAIL load {url}\n{result.stdout}{result.stderr}")
        rows = dict(line.split(",") for line in table.read_text().splitlines()[1:])
        measured = {"req_per_s": float(re.search(r"Requests per second:\s+([\d.]+)", result.stdout).group(1)),
                    "seconds": float(re.search(r"Time taken for tests:\s+([\d.]+)", result.stdout).group(1))}
        return {**measured, **{f"p{p}_ms": float(rows[str(p)]) for p in (50, 95, 99)}}


def measure(command, env, port, args, body, connections, log_text=None):
    base = f"http://127.0.0.1:{port}"
    with tempfile.TemporaryFile() as log:
        started = time.monotonic()
        server = subprocess.Popen(
            [str(c) for c in command], stdout=log, stderr=log,
            env={**os.environ, **env, "SERVER_PORT": str(port)})
        usage = None
        try:
            while True:
                if server.poll() is not None or time.monotonic() - started > 60:
                    log.seek(0)
                    sys.exit(f"FAIL {command[0]} did not answer\n{log.read().decode(errors='replace')[-3000:]}")
                try:
                    urllib.request.urlopen(f"{base}/greeting", timeout=1).read()
                    break
                except OSError:
                    time.sleep(0.002)
            result = {"startup_ms": (time.monotonic() - started) * 1000}
            before_run = len(resets)
            for name, path, posted in (("get", "/greeting?name=Ada", None), ("post", "/orders", body)):
                load(base + path, args.warmup, connections, posted)
                before, _ = cpu_seconds_and_rss(server.pid)
                loaded = load(base + path, args.requests, connections, posted)
                after, _ = cpu_seconds_and_rss(server.pid)
                seconds = loaded.pop("seconds")
                result.update({f"{name}_{k}": v for k, v in loaded.items()})
                result[f"{name}_cpu_s"] = after - before
                result[f"{name}_cpus"] = (after - before) / seconds
            result["resets"] = len(resets) - before_run
        except LoadFailed as failure:
            time.sleep(1)
            ended = server.poll()
            try:
                urllib.request.urlopen(f"{base}/greeting", timeout=5).read()
                answers = "answers"
            except OSError as error:
                answers = f"does not answer: {error}"
            log.seek(0)
            sys.exit(f"{failure}\nserver: {command} env={env} c={connections}\n"
                     f"exit status: {ended}; {answers}\n{log.read().decode(errors='replace')[-3000:]}")
        finally:
            server.send_signal(signal.SIGTERM)
            try:
                _, _, usage = os.wait4(server.pid, 0)
                server.returncode = 0
            except ChildProcessError:
                server.wait()
        if usage:
            # Bytes on macOS, KiB on Linux.
            result["peak_rss_mb"] = usage.ru_maxrss / (1048576 if sys.platform == "darwin" else 1024)
        if log_text is not None:
            log.seek(0)
            log_text.append(log.read().decode(errors="replace"))
    return result


def collector_report(log):
    """The lock and pause lines of a run with the counters on."""
    report = {}
    for kind, fields in re.findall(r"spacebound: gc (lock \w+|pauses): (.*)", log):
        report[kind.split()[-1]] = {k: float(v) for k, v in re.findall(r"(\w+)=([\d.]+)", fields)}
    pauses = sorted(float(p) for p in re.findall(r"spacebound: gc \d+: .*, ([\d.]+) ms", log))
    if pauses:
        report["pause_ms"] = {"p50": pauses[len(pauses) // 2], "p95": pauses[len(pauses) * 95 // 100],
                              "max": pauses[-1]}
    return report


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--compiler", type=Path, default=ROOT / ".build/release/spacebound")
    p.add_argument("--jdk", default=os.environ.get("JAVA_HOME"))
    p.add_argument("--jar", type=Path, default=ROOT / "fixtures/boot/target/beta.jar")
    p.add_argument("--variant", action="append", default=[], metavar="NAME=FLAGS")
    p.add_argument("--rounds", type=int, default=5)
    p.add_argument("--warmup", type=int, default=30000)
    p.add_argument("--requests", type=int, default=60000)
    p.add_argument("--port", type=int, default=18199)
    p.add_argument("--concurrency", default="10", help="numbers of connections, separated by commas")
    p.add_argument("--no-jvm", action="store_true", help="leave out HotSpot")
    p.add_argument("--out", type=Path, default=ROOT / ".build/bench-boot")
    p.add_argument("--json", type=Path)
    args = p.parse_args()
    if not args.jdk:
        p.error("set JAVA_HOME or pass --jdk")
    variants = dict(v.split("=", 1) for v in args.variant) or {"base": ""}

    if not args.jar.exists():
        subprocess.run(["mvn", "-q", "-B", "-f", str(ROOT / "fixtures/boot/pom.xml"), "clean", "package"],
                       check=True, env={**os.environ, "JAVA_HOME": args.jdk})
    app = args.out / "app"
    app.mkdir(parents=True, exist_ok=True)
    (app / "spring.properties").write_text("spring.aot.enabled=true\n")
    body = args.out / "order.json"
    body.write_bytes(ORDER)

    levels = [int(c) for c in args.concurrency.split(",")]
    report = {"rounds": args.rounds, "requests": args.requests, "variants": variants,
              "load_before": os.getloadavg()[0], "builds": {}, "levels": {}, "collector": {}}
    commands, binaries = {}, {}
    for name, flags in variants.items():
        words = flags.split()
        env = dict(w.split("=", 1) for w in words if re.match(r"[A-Z][A-Z0-9_]*=", w))
        flags = " ".join(w for w in words if not re.match(r"[A-Z][A-Z0-9_]*=", w))
        if flags not in binaries:
            binary = args.out / name
            started = time.monotonic()
            built = subprocess.run(
                [str(args.compiler), "build", "--release", "--no-cache", "--jdk", args.jdk,
                 "--missing-classes=runtime", "--reflection=app", *flags.split(), "-o", str(binary),
                 str(app), str(args.jar)], capture_output=True, text=True)
            if built.returncode != 0:
                sys.exit(f"FAIL build {name}\n{built.stderr[-3000:]}")
            binaries[flags] = binary
            report["builds"][name] = {
                "build_s": round(time.monotonic() - started, 1), "binary_bytes": binary.stat().st_size}
            print(f"build {name} " + " ".join(f"{k}={v}" for k, v in report["builds"][name].items()), flush=True)
        commands[name] = ([binaries[flags]], env)
    if not args.no_jvm:
        commands["jvm"] = ([Path(args.jdk) / "bin/java", "-Dspring.aot.enabled=true", "-jar", args.jar], {})

    for connections in levels:
        samples = {name: [] for name in commands}
        for _ in range(args.rounds):
            for name, (command, env) in commands.items():
                samples[name].append(measure(command, env, args.port, args, body, connections))
        level = report["levels"][str(connections)] = {}
        for name, runs in samples.items():
            median = {k: round(statistics.median(r[k] for r in runs), 2) for k in runs[0]}
            median["resets"] = sum(r["resets"] for r in runs)  # a total, not a median
            spread = {k: [round(min(r[k] for r in runs), 2), round(max(r[k] for r in runs), 2)] for k in runs[0]}
            level[name] = {"median": median, "spread": spread}
            print(f"c={connections} {name} " + " ".join(f"{k}={v}" for k, v in median.items()), flush=True)
        for name, (command, env) in commands.items():
            if name == "jvm":
                continue
            log = []
            measure(command, {**env, "SPACEBOUND_GC_LOCK_STATS": "1", "SPACEBOUND_GC_LOG": "1"},
                    args.port, args, body, connections, log)
            counted = collector_report(log[0])
            report["collector"].setdefault(str(connections), {})[name] = counted
            print(f"c={connections} {name} collector {json.dumps(counted)}", flush=True)
    if args.json:
        args.json.write_text(json.dumps(report, indent=1) + "\n")


if __name__ == "__main__":
    main()
