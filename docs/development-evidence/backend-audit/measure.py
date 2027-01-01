#!/usr/bin/env python3
"""Where an incremental `--dev` build of the Boot fixture spends its time.

Run from the repository root after building the release compiler, with `javac` of
the JDK to build against on PATH and fixtures/boot/target/beta.jar built:

    docs/development-evidence/backend-audit/measure.py inventory OUTPUT.json
    docs/development-evidence/backend-audit/measure.py timing OUTPUT.json [rounds]
    docs/development-evidence/backend-audit/measure.py commands OUTPUT.json [runs]
    docs/development-evidence/backend-audit/measure.py memory OUTPUT.json [rounds]

`inventory` builds each scenario once and records every subprocess with its inputs
and outputs. `timing` records the timeline of each scenario and reports medians.
`commands` runs the Clang commands of a body edit again, on their own, and the
linker without its driver. `memory` samples the resident memory of the compiler
and of the processes under it every few milliseconds, and counts the bytes that
each build writes to the cache (macOS only).

The compiler writes its timeline to the file that SPACEBOUND_TRACE names, and with
SPACEBOUND_TRACE_KEEP_TEMP keeps its temporary directory, which this removes.
"""
import ctypes
import hashlib
import json
import os
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import threading
import time

MODE, OUTPUT = sys.argv[1], pathlib.Path(sys.argv[2])
REPEATS = int(sys.argv[3]) if len(sys.argv) > 3 else 5

# The jars of the edit scenarios are those of the incremental benchmark.
BENCHMARK = pathlib.Path(__file__).resolve().parent.parent / "incremental-baseline/run.py"
exec(compile(BENCHMARK.read_text().split("\ndef build(")[0], str(BENCHMARK), "exec"))

# Each one builds after the one before it, into one cache.
SCENARIOS = [
    ("cold", base, "program"),
    ("unchanged", base, "program"),
    ("same inputs, new output", base, "other/program"),
    ("body edit", body, "program"),
    ("added call already made", called, "program"),
    ("newly reachable call", grown, "program"),
    ("added method", added, "program"),
    ("removed method", base, "program"),
]


LIBPROC = ctypes.CDLL(None)


def memory_of(pid):
    """Resident bytes and physical footprint of a process now, or zeros if it has ended.

    Pages that a process freed stay resident until the system wants them; the
    footprint does not count them."""
    usage = (ctypes.c_uint64 * 64)()
    # RUSAGE_INFO_V4: a UUID of two words, then times, wakeups, pageins, wired and resident size.
    if LIBPROC.proc_pid_rusage(pid, 4, ctypes.byref(usage)) != 0:
        return 0, 0
    return usage[8], usage[9]


def descendants(pid):
    found = (ctypes.c_int * 64)()
    count = LIBPROC.proc_listchildpids(pid, found, ctypes.sizeof(found))
    children = [found[i] for i in range(max(count, 0))]
    return children + [grandchild for child in children for grandchild in descendants(child)]


def sample_memory(pid, done, peaks):
    """Keep the highest of the compiler, of what it started, and of both at once."""
    while not done.is_set():
        own = memory_of(pid)
        others = [memory_of(child) for child in descendants(pid)]
        for place, suffix in ((0, "mb"), (1, "footprint_mb")):
            mine, theirs = own[place], sum(other[place] for other in others)
            for key, value in (("compiler", mine), ("children", theirs), ("combined", mine + theirs)):
                peaks[f"{key}_{suffix}"] = max(peaks.get(f"{key}_{suffix}", 0), value / 1e6)
            if theirs:
                key = f"compiler_while_children_{suffix}"
                peaks[key] = max(peaks.get(key, 0), mine / 1e6)
        time.sleep(0.005)


def compile_once(jar, cache, output, keep, peaks=None):
    """One traced build: its statistics, timeline, and temporary directory."""
    staged = output.with_suffix(".jar")
    # The same bytes keep their date, as an unchanged input of a real build does.
    if not staged.exists() or staged.read_bytes() != jar.read_bytes():
        shutil.copyfile(jar, staged)
    stats, trace, log = (output.with_suffix(s) for s in (".json", ".trace", ".log"))
    trace.unlink(missing_ok=True)
    command = [SB, "build", "-o", str(output), "--dev", "--missing-classes=runtime", "--reflection=app",
               "--jdk", JAVA_HOME, "--cache-dir", str(cache), "--stats-json", str(stats), str(app), str(staged)]
    environment = dict(os.environ, SPACEBOUND_TRACE=str(trace))
    if keep:
        environment["SPACEBOUND_TRACE_KEEP_TEMP"] = "1"
    with log.open("w") as out:
        start = time.monotonic()
        child = subprocess.Popen(command, stdout=out, stderr=subprocess.STDOUT, env=environment)
        done = threading.Event()
        sampler = None
        if peaks is not None:
            sampler = threading.Thread(target=sample_memory, args=(child.pid, done, peaks))
            sampler.start()
        _, status, usage = os.wait4(child.pid, 0)
        wall = time.monotonic() - start
        done.set()
        if sampler:
            sampler.join()
    child.returncode = os.waitstatus_to_exitcode(status)
    if child.returncode:
        sys.exit(log.read_text())
    temporary = re.search(r"^spacebound: trace kept (.*)$", log.read_text(), re.M)
    return {
        "wall": wall, "cpu": usage.ru_utime + usage.ru_stime, "peak_rss_mb": usage.ru_maxrss / 1e6,
        "stats": json.loads(stats.read_text()),
        "trace": json.loads(trace.read_text()) if trace.exists() else {"records": [], "counters": {}},
        "temporary": pathlib.Path(temporary.group(1)) if temporary else None,
    }


def files(directory):
    """Every file below `directory`, with what tells that it was written."""
    result = {}
    for path in directory.rglob("*"):
        if path.is_file():
            info = path.stat()
            result[str(path.relative_to(directory))] = (info.st_ino, info.st_size)
    return result


def sha(path):
    with open(path, "rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def inputs_of(arguments):
    """The files that a command reads, and the one that it writes."""
    inputs, output, previous = [], None, ""
    for argument in arguments:
        if previous == "-o":
            output = argument
        elif argument.startswith("-DSPACEBOUND_RESOURCES="):
            inputs.append(argument.split("=", 1)[1].strip('"'))
        elif previous != "-I" and os.path.isfile(argument):
            inputs.append(argument)
        previous = argument
    return inputs, output


def describe(arguments):
    if "-###" in arguments:
        return "probe target triple"
    if "-dumpmachine" in arguments:
        return "ask target"
    if "--version" in arguments:
        return "ask version"
    if "-c" in arguments:
        return "compile " + os.path.basename(arguments[arguments.index("-c") + 1])
    return "link"


def processes(build, before):
    """The subprocesses of a build, and whether they read what those before did."""
    result, seen = [], dict(before)
    for record in build["trace"]["records"]:
        if record["kind"] != "process":
            continue
        arguments = record["detail"]
        purpose = describe(arguments)
        inputs, output = inputs_of(arguments)
        # Objects of the temporary directory are named anew by each build.
        contents = sorted(sha(path) for path in inputs)
        entry = {
            "program": record["name"], "purpose": purpose, "wall": round(record["wall"], 4),
            "arguments": len(arguments), "inputs": len(inputs),
            "input_bytes": sum(os.path.getsize(path) for path in inputs),
        }
        if len(arguments) < 40:
            entry["argv"] = arguments
        if purpose.startswith(("compile", "link")):
            digest = hashlib.sha256("".join(contents).encode()).hexdigest()
            result_digest = sha(output) if output and os.path.isfile(output) else None
            if purpose == "link":
                result_digest = build["output_sha"]
            entry["output_bytes"] = build["output_bytes"] if purpose == "link" else os.path.getsize(output)
            if purpose in before:
                entry["inputs_changed"] = before[purpose][0] != digest
                entry["output_changed"] = before[purpose][1] != result_digest
                if purpose == "link":
                    old = before[purpose][2]
                    entry["inputs_not_of_the_last_link"] = len(set(contents) - old)
            seen[purpose] = (digest, result_digest, set(contents))
        result.append(entry)
    return result, seen


def phases(build):
    return [record for record in build["trace"]["records"] if record["kind"] == "phase"]


def inventory():
    where = WORK / "inventory"
    (where / "other").mkdir(parents=True)
    cache, seen, report = where / "cache", {}, {}
    for name, jar, output in SCENARIOS:
        before = files(cache) if cache.exists() else {}
        build = compile_once(jar, cache, where / output, keep=True)
        after = files(cache)
        written = [key for key, value in after.items() if before.get(key) != value]
        build["output_sha"] = sha(where / output)
        build["output_bytes"] = os.path.getsize(where / output)
        spawned, seen = processes(build, seen)
        stats = build["stats"]
        temporary = build["temporary"]
        kept = files(temporary) if temporary else {}
        report[name] = {
            "wall": round(build["wall"], 3), "cpu": round(build["cpu"], 2),
            "peak_rss_mb": round(build["peak_rss_mb"]),
            "processes": spawned,
            "counters": build["trace"]["counters"],
            "cache_files_written": len(written),
            "cache_bytes_written": sum(after[key][1] for key in written),
            "cache_bytes_written_by_directory": {
                part: sum(after[key][1] for key in written if key.split("/")[0] == part)
                for part in sorted({key.split("/")[0] for key in written})},
            "largest_cache_files_written": sorted(
                ((after[key][1], key) for key in written), reverse=True)[:6],
            "temporary_files": len(kept),
            "temporary_bytes": sum(size for _, size in kept.values()),
            "modules": {key: stats.get(key) for key in (
                "codegen_modules_attempted", "modules_reused", "modules_regenerated", "ir_modules",
                "metadata_modules", "methods_emitted", "ir_bytes_generated", "module_layers",
                "changed_modules", "module_miss_reasons", "module_miss_facts")},
            "analysis": {key: stats.get(key) for key in ("methods_reachable", "classes", "output_bytes")},
        }
        if temporary:
            assert temporary.name.startswith("spacebound-build-"), temporary
            shutil.rmtree(temporary)
        modules = report[name]["modules"]
        if len(modules["changed_modules"] or []) > 20:
            modules["changed_modules"] = len(modules["changed_modules"])
        print(name, round(build["wall"], 2), [p["purpose"] for p in spawned], flush=True)
    return report


def timing():
    samples = {}
    for round_ in range(REPEATS):
        where = WORK / f"round{round_}"
        (where / "other").mkdir(parents=True)
        for name, jar, output in SCENARIOS:
            build = compile_once(jar, where / "cache", where / output, keep=False)
            records = build["trace"]["records"]
            sample = {"wall": build["wall"], "cpu": build["cpu"], "peak_rss_mb": build["peak_rss_mb"]}
            end = 0
            for record in phases(build):
                end = max(end, record["start"] + record["wall"])
                for key in ("wall", "main_thread_cpu", "process_cpu", "child_cpu", "footprint_end",
                            "disk_read", "disk_written", "peak_footprint"):
                    sample[f"{record['name']}.{key}"] = record[key]
            # Before the first phase, and after the last: starting and ending the process.
            sample["outside_trace"] = build["wall"] - end if records else build["wall"]
            for record in records:
                if record["kind"] in ("clang-job", "ir-job", "process"):
                    key = record["kind"] + "." + (describe(record["detail"]) if record["kind"] == "process" else "all")
                    sample[key + ".wall"] = sample.get(key + ".wall", 0) + record["wall"]
                    sample[key + ".count"] = sample.get(key + ".count", 0) + 1
            for key, value in build["trace"]["counters"].items():
                sample["counter." + key] = value
            order = [record["name"] for record in phases(build)]
            samples.setdefault(name, []).append((sample, order))
        print("round", round_ + 1, {name: round(taken[-1][0]["wall"], 2) for name, taken in samples.items()},
              flush=True)
        shutil.rmtree(where)
    report = {}
    for name, taken in samples.items():
        keys = sorted(set().union(*(sample for sample, _ in taken)))
        report[name] = {
            "phase_order": taken[0][1],
            "medians": {key: round(statistics.median(s.get(key, 0) for s, _ in taken), 4) for key in keys},
            "wall_range": [round(f(s["wall"] for s, _ in taken), 3) for f in (min, max)],
        }
    return {"rounds": REPEATS, "scenarios": report}


def memory():
    samples = {}
    for round_ in range(REPEATS):
        where = WORK / f"memory{round_}"
        (where / "other").mkdir(parents=True)
        cache = where / "cache"
        for name, jar, output in SCENARIOS:
            before = {k: (v, (cache / k).stat().st_mtime_ns) for k, v in files(cache).items()} if cache.exists() else {}
            peaks = {}
            build = compile_once(jar, cache, where / output, keep=False, peaks=peaks)
            after = {k: (v, (cache / k).stat().st_mtime_ns) for k, v in files(cache).items()}
            # A file that only got a new date keeps its inode and was not written.
            peaks["cache_written_mb"] = sum(
                v[0][1] for k, v in after.items() if k not in before or before[k][0] != v[0]) / 1e6
            peaks["wall"] = build["wall"]
            peaks["modules_reused"] = build["stats"]["modules_reused"]
            peaks["modules_regenerated"] = build["stats"]["modules_regenerated"]
            samples.setdefault(name, []).append(peaks)
        shutil.rmtree(where)
        print("round", round_ + 1, flush=True)
    return {"rounds": REPEATS, "scenarios": {
        name: {key: round(statistics.median(s.get(key, 0) for s in taken), 3)
               for key in sorted(set().union(*taken))}
        for name, taken in samples.items()}}


def run(command, **options):
    """Median wall and CPU seconds and peak memory of a command."""
    taken = []
    for _ in range(REPEATS):
        start = time.monotonic()
        child = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **options)
        _, status, usage = os.wait4(child.pid, 0)
        wall = time.monotonic() - start
        child.returncode = os.waitstatus_to_exitcode(status)
        if child.returncode:
            sys.exit(subprocess.run(command, capture_output=True, text=True, **options).stderr[:3000])
        taken.append((wall, usage.ru_utime + usage.ru_stime, usage.ru_maxrss / 1e6))
    return {key: round(statistics.median(t[i] for t in taken), 4)
            for i, key in enumerate(("wall", "cpu", "peak_rss_mb"))}


def commands():
    where = WORK / "commands"
    where.mkdir()
    compile_once(base, where / "cache", where / "program", keep=False)
    build = compile_once(body, where / "cache", where / "program", keep=True)
    temporary = build["temporary"]
    report = {}
    for record in build["trace"]["records"]:
        if record["kind"] != "process":
            continue
        clang, arguments = record["name"], list(record["detail"])
        purpose = describe(arguments)
        if purpose == "link":
            arguments[arguments.index("-o") + 1] = str(where / "relinked")
            response = where / "link.args"
            response.write_text("".join('"%s"\n' % a.replace("\\", "\\\\").replace('"', '\\"') for a in arguments))
            report["link: clang driver"] = run([clang, "@" + str(response)])
            # What the driver would run.
            plan = subprocess.run([clang, "-###", "@" + str(response)], capture_output=True, text=True).stderr
            line = [l for l in plan.splitlines() if re.match(r'\s*"[^"]*/ld"', l)][-1]
            linker = [re.sub(r"\\(.)", r"\1", a) for a in re.findall(r'"((?:[^"\\]|\\.)*)"', line)]
            listing = where / "ld.args"
            listing.write_text("".join('"%s"\n' % a.replace("\\", "\\\\").replace('"', '\\"') for a in linker[1:]))
            report["link: ld alone"] = run([linker[0], "@" + str(listing)])
            statistics_ = subprocess.run([linker[0], "@" + str(listing), "-print_statistics"],
                                         capture_output=True, text=True)
            report["link: ld statistics"] = (statistics_.stdout + statistics_.stderr).splitlines()[:60]
            variants = {"without -dead_strip": ["-dead_strip"], "without -x": ["-x"]}
            for label, dropped in variants.items():
                other = where / "ld.variant"
                other.write_text("".join('"%s"\n' % a for a in linker[1:] if a not in dropped))
                report["link: ld " + label] = run([linker[0], "@" + str(other)])
                report["link: ld " + label]["output_bytes"] = os.path.getsize(where / "relinked")
            objects = [a for a in arguments if a.endswith(".o") and os.path.isfile(a)]
            # What joining objects beforehand would change, in time and in size. Only
            # measured: nothing joins them in a build.
            at = linker.index("-o")
            arch = linker[linker.index("-arch") + 1]
            platform = linker[linker.index("-platform_version"):linker.index("-platform_version") + 4]
            modules = [a for a in linker[1:] if a.endswith(".o") and os.path.isfile(a)]
            for groups in (1, 18):
                merged = []
                started = time.monotonic()
                for number in range(groups):
                    part = where / f"part{groups}-{number}.args"
                    part.write_text("".join('"%s"\n' % a for a in modules[number::groups]))
                    merged.append(str(where / f"part{groups}-{number}.o"))
                    subprocess.run([linker[0], "-r", "-keep_private_externs", "-arch", arch, *platform, "-o", merged[-1], "@" + str(part)],
                                   check=True, capture_output=True)
                joining = time.monotonic() - started
                rest = [a for a in linker[1:] if a not in set(modules)]
                other = where / "ld.joined"
                other.write_text("".join('"%s"\n' % a for a in merged + rest))
                label = f"link: ld of {groups} joined objects"
                report[label] = run([linker[0], "@" + str(other)])
                report[label]["output_bytes"] = os.path.getsize(where / "relinked")
                report[label]["seconds_to_join_one_after_another"] = round(joining, 3)
            # The same bytes that the build hashes to check its cached objects, with
            # a SHA-256 that uses the processor's instructions, on one thread.
            hashed = []
            for _ in range(REPEATS):
                start = time.process_time()
                for path in modules:
                    sha(path)
                hashed.append(time.process_time() - start)
            report["hashing the linked objects once"] = {"cpu": round(statistics.median(hashed), 4)}
            report["link: inputs"] = {
                "objects": len(objects), "object_bytes": sum(map(os.path.getsize, objects)),
                "archives": [a for a in arguments if a.endswith(".a")],
                "linker": linker[0], "linker_options": [a for a in linker[1:] if a.startswith("-")],
                "executable_bytes": os.path.getsize(where / "program"),
            }
        elif purpose.startswith("compile"):
            arguments[arguments.index("-o") + 1] = str(where / "again.o")
            report[purpose] = run([clang] + arguments)
            source = arguments[arguments.index("-c") + 1]
            report[purpose]["source_bytes"] = os.path.getsize(source)
            report[purpose]["object_bytes"] = os.path.getsize(where / "again.o")
            syntax = [a for a in arguments if a != "-c"]
            del syntax[syntax.index("-o"):syntax.index("-o") + 2]
            report[purpose + ": preprocess only"] = run([clang, "-E"] + syntax)
            report[purpose + ": frontend only"] = run([clang, "-fsyntax-only"] + syntax)
        else:
            report[purpose] = run([clang] + arguments)
    assert temporary.name.startswith("spacebound-build-"), temporary
    shutil.rmtree(temporary)
    return report


result = {"inventory": inventory, "timing": timing, "commands": commands, "memory": memory}[MODE]()
text = json.dumps(result, indent=1) + "\n"
# Without the paths of the machine that measured.
for path, name in ((str(WORK.resolve()), "<work>"), (str(WORK), "<work>"), (str(ROOT), "<repo>"),
                   (str(pathlib.Path.home()), "<home>")):
    text = text.replace(path, name)
text = re.sub(r"/(private/)?var/folders/[^\"]*?/T/spacebound-build-[0-9A-F-]+", "<build>", text)
OUTPUT.write_text(text)
shutil.rmtree(WORK)
