#!/usr/bin/env python3
"""Random walk of source edits: cached incremental builds against the JVM.

  run.py --sb SPACEBOUND --jdk HOME [--steps 40] [--seed 1] [--work DIR]
         [--skip MUTATION,...] [--verify]

Each mutation switches one change of the program on or off, such as a field
moved in front of the fields that other classes read. Every step toggles one
mutation, rebuilds with the same cache and compares the program's output with
the JVM's. --verify also runs a --verify-module-index build on a copy of the
cache, which fails when a reused object differs from a fresh one. --skip leaves
mutations out, for example those that hit a known bug.
"""
import argparse
import random
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

MUTATIONS = ["field-first", "field-remove", "body", "constant", "superclass-method", "override",
             "interface-super", "interface-default", "clinit", "new-subclass", "enum-constant", "private-method"]


def sources(on):
    f = lambda name: name in on
    return {
        "Main.java": """public class Main {
    public static void main(String[] args) {
        A a = new A();
        System.out.println(B.read(a) + " " + B.write(a) + " " + Constants.LIMIT);
        Shape s = Shapes.make(args.length);
        System.out.println(s.area() + " " + s.describe() + " " + C.total(s));
        Task t = Lambdas.task();
        System.out.println((t instanceof Tagged) + " " + t.run(3) + " " + Lambdas.apply(t));
        for (Color color : Color.values()) System.out.print(Names.of(color) + " ");
        System.out.println();
        System.out.println(D.value + " " + Registry.count() + " " + Callers.call(new Child()));
    }
}
""",
        "A.java": "class A {\n" + ("    long early = 11, other = 12;\n" if f("field-first") else "")
        + "    int one = 1;\n" + ("" if f("field-remove") else "    int gone = 5;\n")
        + "    int two = 2;\n    Object ref = \"ref\";\n}\n",
        "B.java": """class B {
    static int read(A a) { return a.one * 100 + a.two; }
    static String write(A a) { a.ref = "v%s"; a.two += 3; return a.ref + ":" + a.two; }
}
""" % ("2" if f("body") else "1"),
        "Constants.java": "class Constants { static final int LIMIT = %d; }\n" % (20 if f("constant") else 10),
        "Shape.java": "abstract class Shape {\n    abstract int area();\n    String describe() { return \"shape\"; }\n"
        + ("    int extra() { return 9; }\n" if f("superclass-method") else "") + "}\n",
        "Square.java": "class Square extends Shape {\n    int side = 3;\n    int area() { return side * side; }\n"
        + ("    @Override String describe() { return \"square\"; }\n" if f("override") else "") + "}\n",
        "Shapes.java": "class Shapes {\n    static Shape make(int n) { return "
        + ("n > 5 ? new Square() : new Cube()" if f("new-subclass") else "new Square()") + "; }\n}\n",
        "Cube.java": "class Cube extends Square {\n    int area() { return 6 * side * side; }\n"
        "    String describe() { return \"cube\"; }\n}\n",
        "C.java": "class C { static int total(Shape s) { return s.area() + s.describe().length()"
        + (" + s.extra()" if f("superclass-method") else "") + "; } }\n",
        "Tagged.java": "interface Tagged {}\n",
        "Task.java": "interface Task" + (" extends Tagged" if f("interface-super") else "") + " {\n    int run(int x);\n"
        + ("    default String label() { return \"labelled\"; }\n" if f("interface-default") else "") + "}\n",
        "Lambdas.java": "class Lambdas {\n    static Task task() { int k = 4; return x -> x * k; }\n"
        "    static String apply(Task t) { return \"r\" + t.run(5)" + (" + t.label()" if f("interface-default") else "")
        + "; }\n}\n",
        "Color.java": "enum Color { RED, GREEN" + (", BLUE" if f("enum-constant") else "") + " }\n",
        "Names.java": "class Names {\n    static String of(Color c) {\n        switch (c) {\n"
        "            case RED: return \"r\";\n            case GREEN: return \"g\";\n"
        "            default: return \"other\";\n        }\n    }\n}\n",
        "D.java": "class D {\n    static int value;\n    static { value = %s; }\n}\n" % ("Registry.next() + 40" if f("clinit") else "7"),
        "Registry.java": "class Registry {\n    static int n;\n    static int next() { return ++n; }\n"
        "    static int count() { return n; }\n}\n",
        "Parent.java": "class Parent {\n    int visible() { return 1 + secret(); }\n"
        "    private int secret() { return %d; }\n}\n" % (2 if f("private-method") else 1),
        "Child.java": "class Child extends Parent {}\n",
        "Callers.java": "class Callers { static int call(Parent p) { return p.visible(); } }\n",
    }


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--sb", required=True, type=lambda s: str(Path(s).resolve()))
    p.add_argument("--jdk", required=True)
    p.add_argument("--steps", type=int, default=40)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--work", type=Path)
    p.add_argument("--skip", default="")
    p.add_argument("--verify", action="store_true")
    a = p.parse_args()
    work = (a.work or Path(tempfile.mkdtemp(prefix="sb-random-"))).resolve()
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    mutations = [m for m in MUTATIONS if m not in a.skip.split(",")]
    rng = random.Random(a.seed)
    states = {}

    def state(on):
        key = frozenset(on)
        if key not in states:
            root = work / ("state%d" % len(states))
            (root / "src").mkdir(parents=True)
            for name, text in sources(on).items():
                (root / "src" / name).write_text(text)
            subprocess.run([a.jdk + "/bin/javac", "--release", "21", "-d", str(root / "classes")]
                           + sorted(str(f) for f in (root / "src").glob("*.java")), check=True)
            expected = subprocess.run([a.jdk + "/bin/java", "-cp", str(root / "classes"), "Main"],
                                      capture_output=True, text=True, check=True).stdout
            states[key] = (root / "classes", expected)
        return states[key]

    cache, classes, binary = work / "cache", work / "classes", work / "app"
    on, failures = set(), []
    for step in range(a.steps + 1):
        change = "start" if step == 0 else rng.choice(mutations)
        if step:
            on ^= {change}
        source, expected = state(on)
        shutil.rmtree(classes, ignore_errors=True)
        shutil.copytree(source, classes)
        command = [a.sb, "build", "--jdk", a.jdk, "--main-class", "Main", str(classes)]
        built = subprocess.run(command + ["--cache-dir", str(cache), "-o", str(binary)], capture_output=True, text=True)
        got = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60) if not built.returncode else None
        problem = None
        if built.returncode:
            problem = "build failed: " + built.stderr.strip()[-300:]
        elif got.returncode or got.stdout != expected:
            problem = "output differs (exit %d): JVM %r, native %r" % (got.returncode, expected, got.stdout)
        if a.verify and not built.returncode:
            copy = work / "cache-verify"
            shutil.rmtree(copy, ignore_errors=True)
            subprocess.run(["cp", "-c", "-R", str(cache), str(copy)], check=True)
            checked = subprocess.run(command + ["--cache-dir", str(copy), "--verify-module-index", "-o", str(work / "v")],
                                     capture_output=True, text=True)
            if checked.returncode and problem is None:
                problem = "verify-module-index: " + checked.stderr.strip()[-200:]
        label = "step %2d %-18s on={%s}" % (step, change, ",".join(sorted(on)))
        print(("FAIL " if problem else "ok   ") + label + ("\n       " + problem if problem else ""), flush=True)
        if problem:
            failures.append(step)
            # Start over from an empty cache, so that one bug is reported once.
            shutil.rmtree(cache, ignore_errors=True)
    print("%d steps, %d failures" % (a.steps, len(failures)))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
