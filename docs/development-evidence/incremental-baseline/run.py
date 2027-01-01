#!/usr/bin/env python3
"""Time incremental `--dev` builds of the Boot fixture and record their counters.

Run from the repository root after building the release compiler, with `javac` of
the JDK to build against on PATH and fixtures/boot/target/beta.jar built:

    docs/development-evidence/incremental-baseline/run.py OUTPUT.json [runs]

`SB_JOBS` gives `-j`. Each build records its wall and CPU seconds and the peak
resident memory of the compiler.
"""
import json
import os
import pathlib
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import zipfile

ROOT = pathlib.Path.cwd()
SB = os.environ.get("SPACEBOUND", str(ROOT / ".build/release/spacebound"))
JAR = ROOT / "fixtures/boot/target/beta.jar"
SOURCE = (ROOT / "fixtures/boot/src/main/java/com/example/beta/OrderService.java").read_text()
ENTRY = "BOOT-INF/classes/com/example/beta/OrderService.class"
WORK = pathlib.Path(tempfile.mkdtemp(prefix="sb-baseline-"))
JAVA_HOME = str(pathlib.Path(shutil.which("javac")).resolve().parent.parent)


def variant(name, source):
    """The jar with OrderService compiled from `source`."""
    extracted = WORK / "extracted"
    if not extracted.exists():
        with zipfile.ZipFile(JAR) as archive:
            archive.extractall(extracted)
    out = WORK / name
    (out / "src").mkdir(parents=True)
    (out / "src/OrderService.java").write_text(source)
    classpath = [str(extracted / "BOOT-INF/classes")] + [str(p) for p in (extracted / "BOOT-INF/lib").glob("*.jar")]
    subprocess.run(["javac", "--release", "21", "-parameters", "-proc:none", "-cp", os.pathsep.join(classpath),
                    "-d", str(out / "classes"), str(out / "src/OrderService.java")], check=True)
    with zipfile.ZipFile(JAR) as original, zipfile.ZipFile(out / "beta.jar", "w") as edited:
        for info in original.infolist():
            data = (out / "classes/com/example/beta/OrderService.class").read_bytes() \
                if info.filename == ENTRY else original.read(info)
            edited.writestr(info, data)
    return out / "beta.jar"


def replaced(old, new):
    assert SOURCE.count(old) == 1, old
    return SOURCE.replace(old, new)


app = WORK / "app"
app.mkdir()
(app / "spring.properties").write_text("spring.aot.enabled=true\n")
base = variant("base", SOURCE)
body = variant("body", replaced('"at most "', '"no more than "'))
# More code that does what it did: the call sites after it move.
shifted = variant("shifted", replaced("items.size() > shop.limit()", "items.size() * 3 + 1 > shop.limit() * 3 + 1"))
# One more call, which changes what the method does to reachability.
called = variant("called", replaced("items.size() > shop.limit()", "customer.isBlank() || items.size() > shop.limit()"))
# A call with an effect that nothing in the program has.
grown = variant("grown", replaced('"at most "', '"at most " + Math.cbrt(shop.limit()) + " "'))
added = variant("added", replaced("    Collection<Order> all() {", "    int count() {\n        return orders.size();\n    }\n\n    Collection<Order> all() {"))


def build(jar, cache, output):
    staged = output.with_suffix(".jar")
    shutil.copyfile(jar, staged)
    stats = output.with_suffix(".json")
    command = [SB, "build", "-o", str(output), "--dev", "--missing-classes=runtime", "--reflection=app",
               "--jdk", JAVA_HOME, "--cache-dir", str(cache), "--stats-json", str(stats), str(app), str(staged)]
    if os.environ.get("SB_JOBS"):
        command += ["-j", os.environ["SB_JOBS"]]
    log = output.with_suffix(".log")
    with log.open("w") as out:
        start = time.monotonic()
        child = subprocess.Popen(command, stdout=out, stderr=subprocess.STDOUT)
        _, status, usage = os.wait4(child.pid, 0)
        wall = time.monotonic() - start
    child.returncode = os.waitstatus_to_exitcode(status)
    if child.returncode:
        sys.exit(log.read_text())
    result = json.loads(stats.read_text())
    result["wall_seconds"] = wall
    # CPU includes the processes that the compiler ran. Memory is bytes on macOS
    # and KiB on Linux.
    result["cpu_seconds"] = usage.ru_utime + usage.ru_stime
    result["peak_rss_mb"] = usage.ru_maxrss / (1e6 if sys.platform == "darwin" else 1e3)
    return result


def summary(stats):
    flat = {"wall": stats["wall_seconds"], "cpu": stats["cpu_seconds"], "peak_rss_mb": stats["peak_rss_mb"]}
    for key, value in stats["seconds"].items():
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            flat["seconds." + key] = value
    for key, value in stats.items():
        if key.startswith(("module_index_", "reachability_")) or key in ("modules_reused", "ir_modules"):
            if isinstance(value, (int, float)) and not isinstance(value, bool):
                flat[key] = value
    for number, value in enumerate(stats.get("reachability_pass_seconds", [])):
        flat[f"reachability_pass_{number}_seconds"] = value
    return flat


runs = int(sys.argv[2]) if len(sys.argv) > 2 else 5
samples = {}
for round_ in range(runs):
    where = WORK / f"round{round_}"
    (where / "other").mkdir(parents=True)
    cache, second = where / "cache", where / "cache-removal"
    measured = {
        "cold": build(base, cache, where / "program"),
        "body edit": build(body, cache, where / "program"),
        "moved code": build(shifted, cache, where / "program"),
        "added call": build(called, cache, where / "program"),
        "new dependency": build(grown, cache, where / "program"),
        "added method": build(added, cache, where / "program"),
        "another project after it": build(body, cache, where / "other/program"),
    }
    build(added, second, where / "removal")
    measured["removed method"] = build(base, second, where / "removal")
    for name, stats in measured.items():
        samples.setdefault(name, []).append(summary(stats))
    shutil.rmtree(where)
    print("round", round_ + 1, {name: round(s["wall_seconds"], 2) for name, s in measured.items()}, flush=True)

report = {
    "runs": runs,
    "medians": {name: {key: round(statistics.median(s.get(key, 0) for s in taken), 4) for key in sorted(taken[0])}
                for name, taken in samples.items()},
}
pathlib.Path(sys.argv[1]).write_text(json.dumps(report, indent=1) + "\n")
shutil.rmtree(WORK)
