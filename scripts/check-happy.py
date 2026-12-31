#!/usr/bin/env python3
"""Happy-path check: do ordinary programs still compile and match the JVM?

An early signal while working on the compiler, not the full gate. The programs
are in scripts/happy.json; each comes from one of the scripts/check-*.sh gates.

Usage: scripts/check-happy.py              build the compiler, run the core set
       scripts/check-happy.py AREA...      the core set and all programs of the areas
       scripts/check-happy.py --only AREA...   those areas alone
       scripts/check-happy.py --changed [--base REF]
                                           the core set and the areas of the
                                           files changed since REF (main)
       scripts/check-happy.py --self-test  check the table that --changed uses
       scripts/check-happy.py --list       the programs and areas
The area "opt" is the core set built with -O2.

Needs a JDK 21; SPACEBOUND_HAPPY_JDK=home checks another version.
SPACEBOUND=path uses that compiler and builds none.
JOBS=N sets how many programs are built at a time. Everything goes to
.build/happy, so gates can run at the same time.
Exit status: 0 passed, 1 failed, 2 the check could not run.
"""
import argparse
import difflib
import fnmatch
import glob
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / ".build/happy"
BUILD_SECONDS = 120
RUN_SECONDS = 30
SHOWN_LINES = 20

live = set()
live_lock = threading.Lock()


class SetupError(Exception):
    """The check itself cannot run, which says nothing about the compiler."""


class Failure(Exception):
    def __init__(self, what, lines=(), files=()):
        super().__init__(what)
        self.lines, self.files = list(lines), list(files)


def kill(process):
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


def run(command, out, err, seconds, env, cwd=ROOT):
    """Runs a command in its own process group. Returns its exit status, or
    None if it took longer than `seconds`."""
    with open(out, "wb") as stdout, open(err, "wb") if err else open(os.devnull, "wb") as stderr:
        process = subprocess.Popen(
            [str(part) for part in command], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
            stdout=stdout, stderr=stderr if err else subprocess.STDOUT, start_new_session=True)
        with live_lock:
            live.add(process)
        try:
            return process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            return None
        finally:
            kill(process)
            process.wait()
            with live_lock:
                live.discard(process)


def lines_of(path):
    return Path(path).read_text(errors="replace").splitlines()


def is_jdk21(home):
    home = Path(home)
    try:
        release = (home / "release").read_text(errors="replace")
    except OSError:
        return False
    return any(line.startswith('JAVA_VERSION="21') for line in release.splitlines()) and (
        (home / "lib/modules").is_file() or (home / "jmods/java.base.jmod").is_file())


def find_jdk():
    # Another version than 21, to check that one.
    named = os.environ.get("SPACEBOUND_HAPPY_JDK")
    if named:
        if not (Path(named) / "release").is_file():
            raise SetupError(f"SPACEBOUND_HAPPY_JDK is not a JDK: {named}")
        return Path(named)
    candidates = [os.environ.get("JAVA_HOME")]
    if os.access("/usr/libexec/java_home", os.X_OK):
        found = subprocess.run(["/usr/libexec/java_home", "-v", "21"], capture_output=True, text=True)
        candidates.append(found.stdout.strip() if found.returncode == 0 else None)
    candidates += sorted(glob.glob(os.path.expanduser("~/.sdkman/candidates/java/21*")), reverse=True)
    for home in candidates:
        if home and is_jdk21(home):
            return Path(home)
    raise SetupError("need a JDK 21: set JAVA_HOME to one")


def find_compiler(env):
    named = os.environ.get("SPACEBOUND")
    if named:
        path = (ROOT / named).resolve()
        if not os.access(path, os.X_OK):
            raise SetupError(f"SPACEBOUND is not an executable: {path}")
        return path
    started = time.monotonic()
    # The native build system, as in the check scripts: see sb-check-env.sh.
    build = subprocess.run(
        ["swift", "build", "--build-system", "native", "--product", "spacebound"],
        cwd=ROOT, capture_output=True, text=True)
    if build.returncode != 0:
        output = (build.stdout + build.stderr).splitlines()
        errors = [line for line in output if "error:" in line] or output[-SHOWN_LINES:]
        raise Failure("swift build", errors[:SHOWN_LINES])
    print(f"built the compiler in {time.monotonic() - started:.0f} s", flush=True)
    return ROOT / ".build/debug/spacebound"


def load_table():
    return json.loads((ROOT / "scripts/happy.json").read_text())


def load_areas():
    return load_table()["areas"]


def areas_of(path, table, areas):
    """The areas that a changed file asks for, and why. A file that nothing is
    known about asks for all of them."""
    for rule in table:
        if any(fnmatch.fnmatchcase(path, pattern) for pattern in rule["paths"]):
            chosen = list(areas) if rule["areas"] == "all" else rule["areas"]
            return chosen, rule["why"]
    gate = path.removeprefix("scripts/")
    ran = [area for area, suites in areas.items() if any(suite["gate"] == gate for suite in suites)]
    if ran:
        return ran, "its gate"
    return list(areas), "nothing is known about it"


def changed_files(base):
    def git(*arguments):
        result = subprocess.run(["git", *arguments], cwd=ROOT, capture_output=True, text=True)
        if result.returncode != 0:
            raise SetupError(f"git {' '.join(arguments)}: {result.stderr.strip()}")
        return result.stdout

    since = git("merge-base", "HEAD", base).strip()
    # The work tree too, and both names of a moved file.
    names = git("diff", "--name-only", "--no-renames", since).splitlines()
    names += git("ls-files", "--others", "--exclude-standard").splitlines()
    return sorted(set(names))


def areas_of_changes(base, areas):
    table = load_table()["changed"]
    picked = {}
    for path in changed_files(base):
        chosen, why = areas_of(path, table, areas)
        for area in chosen:
            picked.setdefault(area, f"{path} ({why})")
        if not chosen:
            print(f"no area for {path}: {why}")
    for area in areas:
        if area in picked:
            print(f"area {area}: {picked[area]}")
    return list(picked)


def self_test():
    table = load_table()
    areas, rules = table["areas"], table["changed"]
    for rule in rules:
        unknown = [] if rule["areas"] == "all" else [a for a in rule["areas"] if a not in areas]
        assert not unknown, f"no area {unknown}"
    everything = set(areas)
    cases = {
        "runtime/spacebound_runtime.c": everything,
        "Sources/Codegen/Codegen.swift": everything,
        "Sources/Analysis/Dataflow.swift": everything,
        "Sources/Driver/Toolchain.swift": everything,
        "Sources/Analysis/Reachability.swift": everything,
        "some/new/file": everything,
        "Sources/Codegen/ReflectionCalls.swift": {"reflection", "fwprobe"},
        "Sources/Library/LibMeta.swift": {"lib"},
        "scripts/check-gc.sh": {"gc"},
        "fixtures/phase4/src/Ops.java": {"lang"},
        "docs/known-gaps.md": set(),
    }
    for path, want in cases.items():
        got = set(areas_of(path, rules, areas)[0])
        assert got == want, f"{path}: {sorted(got)}, expected {sorted(want)}"
    # A change to the fixtures of a gate of AGENTS.md picks the area that has
    # the programs of that gate.
    gates = (ROOT / "AGENTS.md").read_text()
    for area, suites in areas.items():
        for suite in suites:
            if f"`{suite['gate']}`" not in gates:
                continue
            fixture = suite["sources"][0].split("*")[0].replace("{main}", "Main")
            got = areas_of(fixture + "A.java", rules, areas)[0]
            assert area in got, f"{fixture} does not pick {area}"
    print("the table of changed files is in order")


def program_of(entry):
    program = {"main": entry} if isinstance(entry, str) else dict(entry)
    program.setdefault("name", program["main"])
    return program


def select(areas, names, only):
    unknown = [name for name in names if name != "opt" and name not in areas]
    if unknown:
        raise SetupError(f"no area {', '.join(unknown)}; there are {', '.join(areas)}, opt")
    if only and not names:
        raise SetupError("--only needs an area")
    selected = []
    for area, suites in areas.items():
        for suite in suites:
            for program in map(program_of, suite["programs"]):
                if area in names or (program.get("core") and not only):
                    selected.append((suite, program))
                if "opt" in names and program.get("core"):
                    selected.append((suite, {**program, "name": program["name"] + "@O2",
                                             "flags": program.get("flags", []) + ["-O2"]}))
    return selected


def sources_of(patterns, main):
    files = []
    for pattern in patterns:
        found = sorted(glob.glob(str(ROOT / pattern.replace("{main}", main)), recursive=True))
        if not found:
            raise SetupError(f"no Java sources match {pattern.replace('{main}', main)}")
        files += found
    return files


def digest_of(parts, files=()):
    digest = hashlib.sha256()
    for part in [json.dumps(parts, sort_keys=True).encode()] + [Path(file).read_bytes() for file in files]:
        digest.update(str(len(part)).encode() + b":" + part)
    return digest.hexdigest()[:24]


def publish(temporary, final):
    """Moves a finished directory into place; another run may have been first."""
    try:
        os.rename(temporary, final)
    except OSError:
        if not final.is_dir():
            raise
        shutil.rmtree(temporary)


class Check:
    def __init__(self, jdk, compiler, directory):
        self.jdk, self.compiler, self.directory = jdk, compiler, directory
        # Few builds are large, and those are the ones worth all cores.
        self.jobs = os.cpu_count() or 1
        self.env = {name: value for name, value in os.environ.items()
                    if not name.startswith("SPACEBOUND")}
        self.env["JAVA_HOME"] = str(jdk)
        self.identity = [str(jdk), (jdk / "release").read_text(errors="replace")]
        self.locks, self.locks_lock = {}, threading.Lock()

    def once(self, key, make):
        """The directory WORK/reuse/key, made by `make` unless an earlier run did."""
        final = WORK / "reuse" / key
        with self.locks_lock:
            lock = self.locks.setdefault(key, threading.Lock())
        with lock:
            if not final.is_dir():
                temporary = Path(tempfile.mkdtemp(prefix="new-", dir=WORK / "reuse"))
                try:
                    make(temporary)
                    publish(temporary, final)
                finally:
                    shutil.rmtree(temporary, ignore_errors=True)
        return final

    def classes(self, sources, release, classpath=()):
        options = ["--release", str(release)] if release else []
        key = digest_of(["classes", self.identity, options, [str(path) for path in classpath],
                         [os.path.relpath(file, ROOT) for file in sources]], sources)

        def make(directory):
            log = self.directory / f"javac-{key}.log"
            path = ["-cp", os.pathsep.join(map(str, classpath))] if classpath else []
            command = [self.jdk / "bin/javac", *options, *path, "-d", directory, *sources]
            if run(command, log, None, BUILD_SECONDS, self.env) != 0:
                raise SetupError("javac failed:\n" + "\n".join(lines_of(log)[:SHOWN_LINES]))

        return self.once(key, make)

    def isolated(self, classes, main):
        """The classes of one program alone, for the JVM and the compiler."""
        def make(directory):
            for pattern in (f"{main}.class", f"{main}$*.class"):
                for file in classes.glob(pattern):
                    shutil.copy(file, directory)

        return self.once(digest_of(["isolate", classes.name, main]), make)

    def baseline(self, program, classpath):
        flags = program.get("jvm", [])
        main = program["main"]
        expected = program.get("exit", 0)
        # The names of the class directories are digests of what is in them.
        key = digest_of(["jvm", self.identity, flags, main, [path.name for path in classpath], expected])

        def make(directory):
            command = [self.jdk / "bin/java", *flags, "-cp", os.pathsep.join(map(str, classpath)), main]
            status = run(command, directory / "out", directory / "err", RUN_SECONDS, self.env)
            output = (directory / "out").stat().st_size
            if status != 0:
                output += (directory / "err").stat().st_size
            if status != expected or output == 0:
                shown = lines_of(directory / "err")[:SHOWN_LINES]
                raise SetupError(f"the JVM run of {main} is no baseline: exit {status}, expected "
                                 f"{expected}, {output} bytes of output\n" + "\n".join(shown))
            (directory / "status").write_text(str(status))

        return self.once(key, make)

    def compile(self, command, log, cwd=ROOT):
        status = run([self.compiler, *command], log, None, BUILD_SECONDS, self.env, cwd)
        if status != 0:
            what = f"build took more than {BUILD_SECONDS} s" if status is None else f"build failed (exit {status})"
            raise Failure(what, lines_of(log)[-SHOWN_LINES:], [log])

    def program(self, suite, program):
        main, name = program["main"], program["name"]
        directory = self.directory / name
        directory.mkdir(parents=True)
        release = suite.get("release")

        libraries = []
        for library in suite.get("libs", []):
            sources = sources_of(library["sources"], main)
            libraries.append((library["name"], self.classes(sources, release, [c for _, c in libraries])))
        dependencies = [classes for _, classes in libraries]
        classes = self.classes(sources_of(suite["sources"], main), release, dependencies)
        if suite.get("isolate"):
            classes = self.isolated(classes, main)
        baseline = self.baseline(program, [*dependencies, classes])

        cache = ["--cache-dir", WORK / "cache", "-j", str(self.jobs)]
        jdk = [] if not suite.get("default_jdk", True) else ["--jdk", self.jdk]
        linked = []
        for library, compiled in libraries:
            self.compile(["lib", "--name", library, *cache, *linked, compiled],
                         directory / f"{library}.log", cwd=directory)
            linked += ["--lib", f"{library}.sbmeta"]

        native = directory / "native"
        self.compile(["build", "-o", native, "--main-class", main, *cache, *jdk,
                      *suite.get("flags", []), *program.get("flags", []), *linked, classes],
                     directory / "build.log", cwd=directory if linked else ROOT)

        want_status = int((baseline / "status").read_text())
        for index, environment in enumerate(program.get("runs", [{}])):
            environment = {**program.get("env", {}), **environment}
            label = " ".join(f"{key}={value}" for key, value in environment.items())
            label = f" with {label}" if label else ""
            out, err = directory / f"run{index}.out", directory / f"run{index}.err"
            status = run([native], out, err, RUN_SECONDS, {**self.env, **environment})
            if status is None:
                raise Failure(f"ran for more than {RUN_SECONDS} s{label}", lines_of(out)[-SHOWN_LINES:], [native, out, err])
            for part, got in (("out", out), ("err", err)):
                want = baseline / part
                if want.read_bytes() != got.read_bytes():
                    diff = list(difflib.unified_diff(
                        lines_of(want), lines_of(got), "JVM", "native", lineterm=""))
                    raise Failure(f"std{part} differs{label}", diff[:SHOWN_LINES] or ["(line endings differ)"],
                                  [native, want, got, err])
            if status != want_status:
                raise Failure(f"exit {want_status} (JVM) vs {status} (native){label}",
                              lines_of(err)[-SHOWN_LINES:], [native, err])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("areas", nargs="*")
    parser.add_argument("--only", action="store_true", help="run the named areas without the core set")
    parser.add_argument("--list", action="store_true", help="list the programs and areas")
    parser.add_argument("--changed", action="store_true", help="add the areas of the changed files")
    parser.add_argument("--base", default="main", help="what --changed compares with")
    parser.add_argument("--self-test", action="store_true", help="check the table of --changed")
    arguments = parser.parse_args()
    if arguments.changed and arguments.only:
        parser.error("--changed always runs the core set")

    areas = load_areas()
    if arguments.self_test:
        self_test()
        return 0
    if arguments.changed:
        arguments.areas += areas_of_changes(arguments.base, areas)
    if arguments.list:
        for area, suites in areas.items():
            programs = [program_of(entry) for suite in suites for entry in suite["programs"]]
            print(f"{area}:", " ".join(p["name"] + ("*" if p.get("core") else "") for p in programs))
        print("opt: the programs marked * (the core set), built with -O2")
        return 0

    started = time.monotonic()
    selected = select(areas, arguments.areas, arguments.only)
    # The longest builds first, so that none of them runs alone at the end.
    selected.sort(key=lambda each: not each[1].get("slow"))
    jdk = find_jdk()
    jobs = int(os.environ.get("JOBS") or max(1, (os.cpu_count() or 1) // 3))
    compiler = find_compiler(os.environ)
    for name in ("reuse", "cache", "runs"):
        (WORK / name).mkdir(parents=True, exist_ok=True)
    directory = Path(tempfile.mkdtemp(prefix=time.strftime("%H%M%S-"), dir=WORK / "runs"))
    check = Check(jdk, compiler, directory)

    def timed(suite, program):
        begun = time.monotonic()
        try:
            check.program(suite, program)
            return None, time.monotonic() - begun
        except Failure as failure:
            return failure, time.monotonic() - begun

    failed = []
    pool = ThreadPoolExecutor(jobs)
    try:
        futures = {pool.submit(timed, *each): each for each in selected}
        for future in as_completed(futures):
            suite, program = futures[future]
            failure, seconds = future.result()
            if failure is None:
                print(f"ok {program['name']} {seconds:.1f}s", flush=True)
                continue
            failed.append(suite["gate"])
            print(f"FAIL {program['name']}: {failure} ({seconds:.1f}s)")
            for line in failure.lines:
                print("    " + line[:300])
            for file in failure.files:
                print(f"    see {file}")
            print(f"    then run scripts/{suite['gate']}", flush=True)
    finally:
        # After an error or Ctrl-C, start nothing else and stop what runs.
        pool.shutdown(wait=False, cancel_futures=True)
        with live_lock:
            for process in list(live):
                kill(process)

    total = time.monotonic() - started
    if failed:
        print(f"HAPPY FAILED ({len(failed)} of {len(selected)} programs, {total:.0f} s)")
        return 1
    shutil.rmtree(directory)
    print(f"HAPPY PASSED ({len(selected)} programs, {total:.0f} s; not the full gate)")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SetupError as error:
        print(f"HAPPY COULD NOT RUN: {error}", file=sys.stderr)
        sys.exit(2)
    except Failure as failure:
        print(f"FAIL {failure}")
        for line in failure.lines:
            print("    " + line)
        print("HAPPY FAILED")
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
