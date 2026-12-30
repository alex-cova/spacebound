#!/usr/bin/env python3
"""Cached and pack builds that must match the JVM after edits.

  run.py --sb SPACEBOUND --jdk HOME [--work DIR] [case ...]

Each case writes small Java sources, builds them through several edits with one
compilation cache, and compares every native run with the JVM. Exit status 1
means at least one case produced output that differs from the JVM.

Cases: field-layout-undo (ARCH-009), lambda-interface (ARCH-005),
pack-override (ARCH-010), strip-length-env (CACHE: env var not in the key).
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


class Case:
    def __init__(self, a, name):
        self.a = a
        self.dir = a.work / name
        shutil.rmtree(self.dir, ignore_errors=True)
        self.dir.mkdir(parents=True)
        self.failures = []
        self.step = 0

    def write(self, tree, sources):
        root = self.dir / tree
        shutil.rmtree(root, ignore_errors=True)
        for name, text in sources.items():
            path = root / "src" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        (root / "classes").mkdir(parents=True)
        return root

    def javac(self, root, classpath=None):
        sources = sorted(str(p) for p in (root / "src").rglob("*.java"))
        command = [self.a.jdk + "/bin/javac", "--release", "21", "-d", str(root / "classes")]
        if classpath:
            command += ["-cp", str(classpath)]
        subprocess.run(command + sources, check=True)
        return root / "classes"

    def jvm(self, classpath, main):
        return subprocess.run([self.a.jdk + "/bin/java", "-cp", classpath, main],
                              capture_output=True, text=True, check=True).stdout

    def build(self, args, output, env=None):
        result = subprocess.run([self.a.sb, "build", "--jdk", self.a.jdk, "-o", str(output), *map(str, args)],
                                capture_output=True, text=True, env=dict(os.environ, **(env or {})))
        if result.returncode:
            print(result.stderr[-3000:])
            raise SystemExit("build failed in " + str(self.dir))
        return result

    def compare(self, label, expected, binary):
        self.step += 1
        got = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
        ok = got.returncode == 0 and got.stdout == expected
        print("  %s %s: JVM %r, native %r (exit %d)" % (
            "ok  " if ok else "FAIL", label, expected, got.stdout, got.returncode))
        if not ok:
            self.failures.append(label)


def field_layout_undo(a):
    """B reads a field of A. Edit B, move A's field, then undo B's edit."""
    c = Case(a, "field-layout-undo")
    main = "public class Main { public static void main(String[] x) { System.out.println(B.read(new A())); } }\n"
    a1 = "class A { int a = 1; int b = 2; }\n"
    a2 = "class A { long p = 7, q = 8; int a = 1; int b = 2; }\n"
    b1 = "class B { static int read(A x) { return x.b; } }\n"
    b2 = "class B { static int read(A x) { return x.b + 0; } }\n"
    steps = [("original", a1, b1), ("B's body edited", a1, b2), ("A's layout changed", a2, b2),
             ("B's edit undone", a2, b1)]
    for label, a_java, b_java in steps:
        classes = c.javac(c.write("app", {"Main.java": main, "A.java": a_java, "B.java": b_java}))
        c.build(["--main-class", "Main", "--cache-dir", c.dir / "cache", classes], c.dir / "out")
        c.compare(label, c.jvm(str(classes), "Main"), c.dir / "out")
    return c


def lambda_interface(a):
    """Task gains a superinterface; C only creates a lambda of Task."""
    c = Case(a, "lambda-interface")
    sources = {
        "Main.java": "public class Main { public static void main(String[] x) {\n"
                     "  Object t = C.make(); System.out.println(t instanceof Tagged); ((Task) t).go(); } }\n",
        "Tagged.java": "interface Tagged {}\n",
        "C.java": "class C { static Task make() { return () -> System.out.println(\"go\"); } }\n",
    }
    for label, task in (("Task alone", "interface Task { void go(); }\n"),
                        ("Task extends Tagged", "interface Task extends Tagged { void go(); }\n")):
        classes = c.javac(c.write("app", dict(sources, **{"Task.java": task})))
        c.build(["--main-class", "Main", "--cache-dir", c.dir / "cache", classes], c.dir / "out")
        c.compare(label, c.jvm(str(classes), "Main"), c.dir / "out")
    return c


def class_interface(a):
    """Task gains a superinterface; Impl implements Task and nothing else changes."""
    c = Case(a, "class-interface")
    sources = {
        "Main.java": "public class Main { public static void main(String[] x) {\n"
                     "  Object t = C.make(); System.out.println(t instanceof Tagged); ((Task) t).go(); } }\n",
        "Tagged.java": "interface Tagged {}\n",
        "Impl.java": "class Impl implements Task { public void go() { System.out.println(\"go\"); } }\n",
        "C.java": "class C { static Object make() { return new Impl(); } }\n",
    }
    for label, task in (("Task alone", "interface Task { void go(); }\n"),
                        ("Task extends Tagged", "interface Task extends Tagged { void go(); }\n")):
        classes = c.javac(c.write("app", dict(sources, **{"Task.java": task})))
        c.build(["--main-class", "Main", "--cache-dir", c.dir / "cache", classes], c.dir / "out")
        c.compare(label, c.jvm(str(classes), "Main"), c.dir / "out")
    return c


def pack_override(a):
    """A pack made from one project must still dispatch to its overrides."""
    c = Case(a, "pack-override")
    dep = c.javac(c.write("dep", {"lib/Base.java":
        "package lib; public class Base { public String hook() { return \"base\"; }\n"
        "  public String call() { return hook(); } }\n"}))
    app = c.javac(c.write("app", {
        "app/Sub.java": "package app; public class Sub extends lib.Base {\n"
                        "  @Override public String hook() { return \"override\"; } }\n",
        "app/Main.java": "package app; public class Main { public static void main(String[] x) {\n"
                         # With a plain Base too, Base.hook is compiled into the pack, and a
                         # direct call to it answers wrongly instead of trapping.
                         "  if (x.length > 9) return;\n"
                         "  System.out.println(new Sub().call());\n"
                         "  System.out.println(new lib.Base().call()); } }\n"}), classpath=dep)
    expected = c.jvm("%s%s%s" % (dep, os.pathsep, app), "app.Main")
    c.build(["--main-class", "app.Main", "--cache-dir", c.dir / "plain", app, dep], c.dir / "plain-out")
    c.compare("whole-program build", expected, c.dir / "plain-out")
    packs = c.dir / "packs"
    subprocess.run([a.sb, "pack", "create", "--name", "dep", "--cache-dir", str(packs),
                    "--from-project", str(app), "--main-class", "app.Main", "--jdk", a.jdk, str(dep)],
                   check=True, capture_output=True, text=True)
    pack = subprocess.run([a.sb, "pack", "path", "dep", "--cache-dir", str(packs)],
                          check=True, capture_output=True, text=True).stdout.strip()
    c.build(["--pack", pack, "--main-class", "app.Main", "--cache-dir", c.dir / "cache", app], c.dir / "out")
    c.compare("build with the project's pack", expected, c.dir / "out")
    return c


def strip_length_env(a):
    """SPACEBOUND_STRIP_LENGTH changes generated code, so it must miss the cache."""
    c = Case(a, "strip-length-env")
    classes = c.javac(c.write("app", {"Main.java":
        "public class Main { static int sum(int n) { int s = 0; for (int i = 0; i < n; i++) s += i; return s; }\n"
        "  public static void main(String[] x) { System.out.println(sum(10000)); } }\n"}))
    args = ["-O2", "--java-ir", "--main-class", "Main", "--cache-dir", c.dir / "cache", classes]
    c.build(args, c.dir / "first", env={"SPACEBOUND_JAVA_IR_LOG": "1"})
    second = c.build(args, c.dir / "second", env={"SPACEBOUND_JAVA_IR_LOG": "1", "SPACEBOUND_STRIP_LENGTH": "3"})
    regenerated = "Main.sum(I)I: polls" in second.stderr
    print("  %s second build regenerated Main.sum with the new strip length: %s" % (
        "ok  " if regenerated else "FAIL", regenerated))
    if not regenerated:
        c.failures.append("stale object reused")
    return c


CASES = {"field-layout-undo": field_layout_undo, "lambda-interface": lambda_interface,
         "class-interface": class_interface,
         "pack-override": pack_override, "strip-length-env": strip_length_env}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--sb", required=True, type=lambda s: str(Path(s).resolve()))
    p.add_argument("--jdk", required=True)
    p.add_argument("--work", type=Path)
    p.add_argument("cases", nargs="*", help="default: all of " + ", ".join(CASES))
    a = p.parse_args()
    if set(a.cases) - set(CASES):
        p.error("unknown case: " + ", ".join(set(a.cases) - set(CASES)))
    a.work = (a.work or Path(tempfile.mkdtemp(prefix="sb-staleness-"))).resolve()
    failed = []
    for name in a.cases or CASES:
        print(name)
        if CASES[name](a).failures:
            failed.append(name)
    print("differs from the JVM: " + (", ".join(failed) or "none"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
