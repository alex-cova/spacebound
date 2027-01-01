#!/usr/bin/env python3
"""Programs that share one compilation cache.

Builds small programs that have a library in common, through changes that
must not reuse the wrong object, and compares each with the JVM. Needs javac
and java of a JDK with jmods.

Usage: scripts/check-shared-cache.py
SPACEBOUND names the compiler (default: build and use .build/debug), SB_CHECK_TMP
the scratch directory, and OTHER_JDK the home of another JDK to share a cache with.
"""
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parent.parent
TMP = pathlib.Path(os.environ.get("SB_CHECK_TMP") or tempfile.gettempdir()) / "spacebound-shared-cache"
SB = os.environ.get("SPACEBOUND")
failures = []

LIBRARY = {
    "lib/Shape.java": """package lib;
public class Shape {
    protected int side = 3;
    public int area() { return side * side; }
    public String name() { return "square"; }
    public final String describe() { return name() + " " + area(); }
}""",
    "lib/Greeter.java": "package lib; public interface Greeter { String greet(); }",
    "lib/Tools.java": """package lib;
import java.io.*;
import java.util.*;
public class Tools {
    public static String run(Shape shape) { return shape.describe(); }
    public static String fields(Object o) {
        var names = new TreeSet<String>();
        for (var field : o.getClass().getDeclaredFields()) names.add(field.getName());
        return names.toString();
    }
    public static String greetings() {
        var all = new ArrayList<String>();
        for (var g : ServiceLoader.load(Greeter.class)) all.add(g.greet());
        return all.toString();
    }
    public static String resource(String name) throws IOException {
        try (var in = Tools.class.getClassLoader().getResourceAsStream(name)) {
            return in == null ? "none" : new String(in.readAllBytes()).trim();
        }
    }
}""",
}

# The same names with another layout and other code.
LIBRARY_2 = dict(LIBRARY, **{"lib/Shape.java": """package lib;
public class Shape {
    protected long padding = 7;
    protected int side = 5;
    public int area() { return side * side + (int) padding; }
    public String name() { return "second"; }
    public final String describe() { return name() + " " + area(); }
}"""})

PROGRAM_A = {
    "one/Main.java": """package one;
import lib.*;
public class Main {
    public static void main(String[] args) throws Exception {
        System.out.println(Tools.run(new Shape()));
        System.out.println(Tools.fields(new Shape()));
        System.out.println(Tools.greetings() + Tools.resource("greeting.txt"));
    }
}""",
}

# A subclass that overrides what the library calls, and more to reflect on.
PROGRAM_B = {
    "two/Start.java": """package two;
import lib.*;
public class Start {
    static class Circle extends Shape {
        int radius = 2;
        @Override public int area() { return 3 * radius * radius; }
        @Override public String name() { return "circle"; }
    }
    public static class Hello implements Greeter { public String greet() { return "hello"; } }
    public static void main(String[] args) throws Exception {
        System.out.println(Tools.run(new Circle()));
        System.out.println(Tools.run(new Shape()));
        System.out.println(Tools.fields(new Circle()) + Tools.fields(new Shape()));
        System.out.println(Class.forName("two.Start$Hello").getDeclaredMethods()[0].getName());
        System.out.println(Tools.greetings() + Tools.resource("greeting.txt"));
    }
}""",
    "META-INF/services/lib.Greeter": "two.Start$Hello\n",
    "greeting.txt": "from two\n",
}


def run(command, **options):
    return subprocess.run([str(c) for c in command], capture_output=True, text=True, **options)


def jar(path, sources, classpath=(), reverse=False, java=None):
    work = path.with_suffix(".d")
    shutil.rmtree(work, ignore_errors=True)
    source, classes = work / "src", work / "classes"
    classes.mkdir(parents=True)
    for name, text in sources.items():
        file = (source if name.endswith(".java") else classes) / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
    javac = [java / "bin/javac" if java else "javac", "--release", "21", "-d", classes]
    if classpath:
        javac += ["-cp", os.pathsep.join(map(str, classpath))]
    done = run(javac + sorted(source.rglob("*.java")))
    if done.returncode:
        sys.exit(done.stderr)
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w") as archive:
        for file in sorted((f for f in classes.rglob("*") if f.is_file()), reverse=reverse):
            archive.write(file, file.relative_to(classes))
    return path


def check(label, condition, detail=""):
    print(("ok " if condition else "FAIL ") + label)
    if not condition:
        failures.append(label)
        if detail:
            print(detail[-3000:])


def build(name, cache, main, inputs, flags=(), java=None):
    output = TMP / "bin" / name
    output.parent.mkdir(parents=True, exist_ok=True)
    stats = TMP / "bin" / (name + ".json")
    command = [SB, "build", "--cache-dir", TMP / cache, "--stats-json", stats, "--main-class", main,
               "--reflection=app", "-o", output, *flags, *inputs]
    if java:
        command[2:2] = ["--jdk", java]
    done = run(command)
    if done.returncode:
        check(name + " builds", False, done.stdout + done.stderr)
        return None, {}
    return output, json.loads(stats.read_text())


def same_as_jvm(label, program, main, inputs, java=None):
    want = run([java / "bin/java" if java else "java", "-cp", os.pathsep.join(map(str, inputs)), main])
    if program is None:
        return
    got = run([program])
    check(label, (got.stdout, got.returncode) == (want.stdout, want.returncode),
          f"JVM:\n{want.stdout}{want.stderr}\nnative:\n{got.stdout}{got.stderr}")


def case(label, name, cache, main, inputs, flags=(), java=None):
    """Builds, compares with the JVM and, through the verification flags, with
    what a build without the cache's answers makes."""
    program, stats = build(name, cache, main, inputs, flags, java)
    same_as_jvm(label, program, main, inputs, java)
    return stats


def verified(label, name, cache, main, inputs, flags=(), java=None):
    program, _ = build(name, cache, main, inputs,
                       [*flags, "--verify-module-index", "--verify-reachability"], java)
    check(label + " (verified against a rebuild)", program is not None)


def layer(stats, name, outcome):
    return stats.get("module_layers", {}).get(name, {}).get(outcome, 0)


def main():
    global SB
    if not SB:
        if subprocess.run(["swift", "build"], cwd=ROOT).returncode:
            sys.exit(1)
        SB = ROOT / ".build/debug/spacebound"
    shutil.rmtree(TMP, ignore_errors=True)
    one = TMP / "project-one"
    two = TMP / "elsewhere/project-two"
    lib = jar(one / "shapes-1.0.jar", LIBRARY)
    a = jar(one / "a.jar", PROGRAM_A, [lib])
    lib_copy = two / "shapes-1.0.jar"
    two.mkdir(parents=True)
    shutil.copy(lib, lib_copy)
    b = jar(two / "b.jar", PROGRAM_B, [lib_copy])

    case("first program", "a", "shared", "one.Main", [a, lib])
    stats = case("second program with the same library", "b", "shared", "two.Start", [b, lib_copy])
    check("second program reuses JDK modules", layer(stats, "jdk", "reused") > 100, str(stats.get("module_layers")))
    check("second program reuses library modules", layer(stats, "library", "reused") > 0,
          str(stats.get("module_layers")))
    verified("second program", "b-verify", "shared", "two.Start", [b, lib_copy])
    verified("first program again", "a-verify", "shared", "one.Main", [a, lib])

    repacked = jar(TMP / "repacked/other-name.jar", PROGRAM_B, [lib_copy], reverse=True)
    stats = case("repacked program jar", "b-repacked", "shared", "two.Start", [repacked, lib_copy])
    check("repacking regenerates no module", stats.get("modules_regenerated") == 0,
          str(stats.get("module_miss_reasons")))

    changed = jar(TMP / "changed/shapes-1.0.jar", LIBRARY_2)
    case("changed library under the same name", "a-changed", "shared", "one.Main", [a, changed])
    verified("changed library", "a-changed-verify", "shared", "one.Main", [a, changed])
    case("changed library, second program", "b-changed", "shared", "two.Start", [b, changed])
    case("the earlier library again", "a-back", "shared", "one.Main", [a, lib])

    resources = dict(PROGRAM_B, **{"greeting.txt": "changed\n", "META-INF/services/lib.Greeter": ""})
    without = jar(TMP / "resources/b.jar", resources, [lib])
    case("changed resource and service providers", "b-resources", "shared", "two.Start", [without, lib])

    for flags in (["--dev"], ["-O2"]):
        stats = case(f"another profile {flags[0]}", "b" + flags[0], "shared", "two.Start", [b, lib], flags)
        check(f"{flags[0]} says what differs", stats.get("module_cache_context_changes") != [],
              str(stats.get("module_cache_context_changes")))

    # Two programs at a time write to and read from one new cache.
    programs = [("a", "one.Main", [a, lib]), ("b", "two.Start", [b, lib_copy])]
    with ThreadPoolExecutor(6) as pool:
        built = list(pool.map(
            lambda i: build(f"parallel-{i}", "parallel", programs[i % 2][1], programs[i % 2][2])[0], range(6)))
    for i, program in enumerate(built):
        same_as_jvm(f"concurrent build {i}", program, programs[i % 2][1], programs[i % 2][2])
    for name, entry, inputs in programs:
        stats = case(f"after concurrent builds, {name}", name + "-after", "parallel", entry, inputs)
        check(f"concurrent builds kept the records of {name}", stats.get("modules_regenerated") == 0,
              str(stats.get("module_miss_reasons")))

    damaged = [f for f in (TMP / "shared/module-index").rglob("*.shard")]
    damaged += [f for f in (TMP / "shared/reachability").rglob("*") if f.suffix in (".bin", ".delta", ".fmt")]
    for index, file in enumerate(damaged):
        data = bytearray(file.read_bytes())
        if not data:
            continue
        if index % 3 == 0:
            del data[len(data) // 2:]
        else:
            data[len(data) // 2] ^= 1
        file.write_bytes(data)
    stats = case("damaged indexes", "b-damaged", "shared", "two.Start", [b, lib])
    check("damaged indexes are misses", stats.get("modules_reused") == 0, str(stats.get("modules_reused")))
    for index, file in enumerate(sorted((TMP / "shared/objects").rglob("*.o"))):
        if index % 2:
            file.unlink()
    case("half of the objects evicted", "a-evicted", "shared", "one.Main", [a, lib])

    other = os.environ.get("OTHER_JDK")
    if other:
        other = pathlib.Path(other)
        stats = case("another JDK, same cache", "b-jdk", "shared", "two.Start", [b, lib], java=other)
        verified("another JDK", "b-jdk-verify", "shared", "two.Start", [b, lib], java=other)
        print("  another JDK:", stats.get("module_layers"))

    print("SHARED CACHE " + ("FAILED: " + ", ".join(failures) if failures else "PASSED"))
    sys.exit(1 if failures else 0)


main()
