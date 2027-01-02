#!/usr/bin/env python3
"""The Spring Boot application of fixtures/boot under load, native and on HotSpot.

Builds the application once per variant with `--release --no-cache`, then starts
the variants and the JVM in turns, warms each up, and measures a GET and a POST
endpoint with ApacheBench. A variant is a name and the flags it adds:

    scripts/bench-boot.py --variant off= --variant on=--inline-alloc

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


def load(url, count, body):
    command = ["ab", "-q", "-k", "-l", "-n", str(count), "-c", "10"]
    if body:
        command += ["-p", str(body), "-T", "application/json"]
    result = subprocess.run([*command, url], capture_output=True, text=True)
    wrong = re.search(r"Failed requests:\s+[1-9]", result.stdout)
    # Every answer of the POST is 201, which `ab` calls "Non-2xx" only if it is not.
    if result.returncode != 0 or wrong or "Non-2xx" in result.stdout:
        sys.exit(f"FAIL load {url}\n{result.stdout}{result.stderr}")
    return float(re.search(r"Requests per second:\s+([\d.]+)", result.stdout).group(1))


def measure(command, port, warmup, count, body):
    base = f"http://127.0.0.1:{port}"
    with tempfile.TemporaryFile() as log:
        started = time.monotonic()
        server = subprocess.Popen(
            [str(c) for c in command], stdout=log, stderr=log, env={**os.environ, "SERVER_PORT": str(port)})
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
            for name, path, posted in (("get", "/greeting?name=Ada", None), ("post", "/orders", body)):
                load(base + path, warmup, posted)
                before, _ = cpu_seconds_and_rss(server.pid)
                result[f"{name}_req_per_s"] = load(base + path, count, posted)
                after, rss = cpu_seconds_and_rss(server.pid)
                result[f"{name}_cpu_s"] = after - before
            result["rss_mb"] = rss
        finally:
            server.send_signal(signal.SIGTERM)
            server.wait()
    return result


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

    report = {"rounds": args.rounds, "requests": args.requests, "variants": variants, "builds": {}, "median": {}}
    commands = {}
    for name, flags in variants.items():
        binary = args.out / name
        started = time.monotonic()
        built = subprocess.run(
            [str(args.compiler), "build", "--release", "--no-cache", "--jdk", args.jdk,
             "--missing-classes=runtime", "--reflection=app", *flags.split(), "-o", str(binary), str(app), str(args.jar)],
            capture_output=True, text=True)
        if built.returncode != 0:
            sys.exit(f"FAIL build {name}\n{built.stderr[-3000:]}")
        report["builds"][name] = {"build_s": round(time.monotonic() - started, 1), "binary_bytes": binary.stat().st_size}
        print(f"build {name} " + " ".join(f"{k}={v}" for k, v in report["builds"][name].items()), flush=True)
        commands[name] = [binary]
    commands["jvm"] = [Path(args.jdk) / "bin/java", "-Dspring.aot.enabled=true", "-jar", args.jar]

    samples = {name: [] for name in commands}
    for _ in range(args.rounds):
        for name, command in commands.items():
            samples[name].append(measure(command, args.port, args.warmup, args.requests, body))
    for name, runs in samples.items():
        median = report["median"][name] = {k: round(statistics.median(r[k] for r in runs), 2) for k in runs[0]}
        spread = {k: [round(min(r[k] for r in runs), 1), round(max(r[k] for r in runs), 1)] for k in runs[0]}
        report.setdefault("spread", {})[name] = spread
        print(f"{name} " + " ".join(f"{k}={v}" for k, v in median.items()), flush=True)
    if args.json:
        args.json.write_text(json.dumps(report, indent=1) + "\n")


if __name__ == "__main__":
    main()
