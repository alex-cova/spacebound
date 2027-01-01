#!/usr/bin/env python3
"""Builds that take the results of an earlier search for reachability.

Builds a small program, edits it and builds it again with one cache. Each such
build runs with `--verify-reachability`, which also searches as a whole and
fails if anything differs. Its program is compared with the JVM's and with a
build that has no cache, and its counters say whether it took the earlier
results or why it did not. Needs javac and java of a JDK with jmods.

Usage: scripts/check-incremental-reachability.py [CASE...]
SPACEBOUND names the compiler (default: build and use .build/debug) and
SB_CHECK_TMP the scratch directory.
"""
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parent.parent
TMP = pathlib.Path(os.environ.get("SB_CHECK_TMP") or tempfile.gettempdir()) / "spacebound-incremental"
SB = os.environ.get("SPACEBOUND")

BASE = """import java.util.*;
public class Main {
    interface Shape { String name(); }
    static final class Square implements Shape { public String name() { return "square"; } }
    static final class Circle implements Shape { public String name() { return "circle"; } }
    public static class Plugin { public String toString() { return "plugin"; } }
    public static class Other { public String toString() { return "other"; } }

    static String greeting() { String text = "hello"; return text; }
    static String unused() { return "unused " + new Circle().name(); }
    static Shape shape() { return new Square(); }
    static boolean even(int n) { return n == 0 || odd(n - 1); }
    static boolean odd(int n) { return n != 0 && even(n - 1); }
    static String number() { return String.format("%d", 42); }
    // The proofs about format strings follow this one to its callers.
    static String shown(String form) { return String.format(form, 7); }
    static String words() { return Arrays.toString("a1b2c".split("[0-9]")); }
    static String made() throws Exception {
        return Class.forName("Main$Plugin").getDeclaredConstructor().newInstance().toString();
    }
    static String joined(int n) { Runnable quiet = () -> {}; quiet.run(); return "n=" + n; }

    public static void main(String[] args) throws Exception {
        System.out.println(greeting());
        System.out.println(shape().name());
        System.out.println(even(10) + " " + odd(7));
        System.out.println(number() + " " + words() + shown("%d"));
        System.out.println(made());
        System.out.println(joined(3));
        System.out.println(Helper.twice("ab") + Finder.answer());
        // Never run: a method that looks for a name its caller passes.
        if (args.length > 99) Finder.call(Finder.class, args[0]);
    }
}

class Helper {
    static String twice(String s) { return s + s; }
}

class Finder {
    static Object call(Class<?> type, String name) throws Exception { return type.getMethod(name).invoke(null); }
    public static String answer() { return "42"; }
}
"""

REUSED = None
CHANGED = "what a reached method does to the search changed"
SHAPE = "the members, hierarchy or metadata of a class changed"
UNSUPPORTED = "a changed method cannot be compared"
UNPERFORMED = "an added effect is not performed elsewhere"

# The edits of `BASE`, and what the build after each one must do.
CASES = {
    "literal": ([('"hello"', '"hi there"')], REUSED),
    # Code before `invokedynamic` moves its call site.
    "moved call site": (
        [('Runnable quiet = () -> {}; quiet.run();', 'n = n * 31 + n / 2; Runnable quiet = () -> {}; quiet.run();')],
        REUSED),
    "statements": (
        [('String text = "hello";', 'String text = "hello"; for (int i = 0; i < 3; i++) text += i;')], REUSED),
    "arithmetic in a cycle": ([('return n == 0 || odd(n - 1);', 'return n <= 0 || odd(n - 1);')], REUSED),
    "call out of a cycle": (
        [('return n == 0 || odd(n - 1);', 'return n == 0 && unused() != null || odd(n - 1);')], UNPERFORMED),
    "added call": ([('String text = "hello";', 'String text = unused();')], UNPERFORMED),
    # Calls whose every effect some method has already.
    "a call that is made elsewhere": (
        [('String text = "hello";', 'String text = "hello"; shape().name();')], REUSED),
    "a call into a cycle": ([('return n == 0 || odd(n - 1);', 'return n == 0 && !even(1) || odd(n - 1);')], REUSED),
    "a call that another class makes": (
        [('return s + s;', 'return s + s + java.util.Arrays.toString(new String[0]);')], REUSED),
    # The proof of it is in the summaries, which pruning can remove.
    "a call that another class makes, without summaries": (
        [('return s + s;', 'return s + s + java.util.Arrays.toString(new String[0]);')], UNPERFORMED),
    "an object of a class that has them": (
        [('String text = "hello";', 'new Square(); String text = "hello";')], REUSED),
    # Calls that have an effect which nothing has.
    "a call of a method that is not reached": (
        [('String text = "hello";', 'unused(); String text = "hello";')], UNPERFORMED),
    "an object of a class that has none": (
        [('String text = "hello";', 'new Other(); String text = "hello";')], UNPERFORMED),
    "a lookup of a class by name": (
        [('String text = "hello";', 'try { Class.forName("Main$Other"); } catch (Exception e) {} String text = "hello";')],
        UNPERFORMED),
    "a call of the JDK that nothing makes": (
        [('String text = "hello";', 'String text = "hello" + Math.cbrt(8);')], UNPERFORMED),
    "a first call through an interface": (
        [('String text = "hello";', 'CharSequence chars = "hello"; chars.charAt(0); String text = "hello";')],
        UNPERFORMED),
    # These are calls that the proofs about format strings read.
    "another format for a parameter": (
        [('String text = "hello";', 'shown("%h"); String text = "hello";')], CHANGED,
        # With a call by reflection the proofs cannot tell what `shown` gets.
        [('type.getMethod(name).invoke(null)', 'type.getMethod(name)'),
         ('getDeclaredConstructor().newInstance().toString()', 'getDeclaredConstructor().toString()')]),
    "removed call": ([('System.out.println(even(10) + " " + odd(7));', '')], CHANGED),
    "other override": ([('return new Square();', 'return new Circle();')], CHANGED),
    "other class by name": ([('"Main$Plugin"', '"Main$Other"')], CHANGED),
    "other format": ([('String.format("%d", 42)', 'String.format("%08.3f", 42.0)')], CHANGED),
    "other pattern": ([('split("[0-9]")', 'split("(?<=[0-9])")')], CHANGED),
    "name of a JDK class": ([('"hello"', '"java.util.ArrayList"')], CHANGED),
    "added method": ([('static String greeting()', 'static int one() { return 1; }\n    static String greeting()')], SHAPE),
    "added field": ([('static String greeting()', 'static int count;\n    static String greeting()')], SHAPE),
    "added lambda": (
        [('String text = "hello";', 'java.util.function.Supplier<String> s = () -> "hello"; String text = s.get();')],
        SHAPE),
    "method reference": (
        [('String text = "hello";', 'java.util.function.Supplier<Shape> s = Main::shape; String text = "" + s.get().name();')],
        UNPERFORMED),
    "another class": ([('return s + s;', 'return s + "-" + s;')], REUSED),
    "beside a lookup by name": ([('return "42";', 'return "43";')], UNSUPPORTED),
    # Nothing reaches the method, so nothing of it counts.
    "unreached method": ([('return "unused " + new Circle().name();', 'return "" + Math.abs(-1);')], REUSED),
}


def run(command, **kwargs):
    return subprocess.run(command, capture_output=True, text=True, timeout=900, **kwargs)


def compile_java(directory, source):
    (directory / "src").mkdir(parents=True)
    (directory / "src/Main.java").write_text(source)
    done = run(["javac", "--release", "21", "-g", "-d", str(directory / "classes"), str(directory / "src/Main.java")])
    if done.returncode:
        raise RuntimeError(done.stderr)
    return directory / "classes"


def build(classes, directory, *extra):
    output, stats = directory / "program", directory / "stats.json"
    done = run([SB, "build", "--main-class", "Main", "-o", str(output), "--stats-json", str(stats), *extra,
                str(classes)])
    if done.returncode:
        raise RuntimeError(done.stdout + done.stderr)
    return output, json.loads(stats.read_text())


def outcome(command):
    done = run(command)
    return done.returncode, done.stdout, done.stderr


def check(name):
    # The edits, what the build must do, and what to change in `BASE` first.
    edits, expected, *first_edits = CASES[name]
    base = BASE
    for old, new in first_edits[0] if first_edits else []:
        assert base.count(old) == 1, (name, old)
        base = base.replace(old, new)
    source = base
    for old, new in edits:
        assert source.count(old) == 1, (name, old)
        source = source.replace(old, new)
    where = TMP / name.replace(" ", "-")
    # One directory of classes, as a build tool has it.
    classes = compile_java(where / "base", base)
    work = where / "work"
    shutil.copytree(classes, work)
    cached = ["--cache-dir", str(where / "cache"), "--verify-reachability"]
    _, first = build(work, where, *cached)
    shutil.rmtree(work)
    shutil.copytree(compile_java(where / "edited", source), work)
    if name.endswith("without summaries"):
        shutil.rmtree(where / "cache/reachability/summaries")
    program, stats = build(work, where, *cached)
    problems = []
    jvm = outcome(["java", "-cp", str(work), "Main"])
    if outcome([str(program)]) != jvm:
        problems.append(f"differs from the JVM: {outcome([str(program)])} != {jvm}")
    (where / "clean").mkdir()
    clean, _ = build(work, where / "clean", "--no-cache")
    if outcome([str(clean)]) != jvm:
        problems.append("the build without a cache differs from the JVM")
    reused = stats["reachability_delta_calls_reused"]
    reasons = stats["reachability_delta_fallback_reasons"]
    if expected is REUSED:
        if not reused or reasons:
            problems.append(f"expected the earlier results, got reused={reused} reasons={reasons} "
                            f"{stats['reachability_delta_fallback_detail']}")
    elif expected not in reasons or reused:
        problems.append(f"expected '{expected}', got reused={reused} reasons={reasons} "
                        f"{stats['reachability_delta_fallback_detail']}")
    # Building the same again takes them whatever the edit was.
    _, again = build(work, where, *cached)
    if not again["reachability_delta_calls_reused"] or again["reachability_delta_fallbacks"]:
        problems.append(f"the same program again: {again['reachability_delta_fallback_reasons']}")
    return problems


def main():
    global SB
    if not SB:
        subprocess.run(["swift", "build", "--build-system", "native"], cwd=ROOT, check=True)
        SB = str(ROOT / ".build/debug/spacebound")
    shutil.rmtree(TMP, ignore_errors=True)
    TMP.mkdir(parents=True)
    names = sys.argv[1:] or list(CASES)
    failed = 0
    with ThreadPoolExecutor(max_workers=3) as pool:
        for name, future in [(name, pool.submit(check, name)) for name in names]:
            try:
                problems = future.result()
            except Exception as error:
                problems = [str(error)[-2000:]]
            print(("FAIL " if problems else "ok   ") + name, flush=True)
            for problem in problems:
                print("     " + problem)
            failed += bool(problems)
    print(f"{len(names) - failed} of {len(names)} passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
