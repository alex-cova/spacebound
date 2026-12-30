#!/usr/bin/env python3
"""Warm-cache and incremental checks for the Java-semantics programs.

1. Builds each program in --programs twice with one cache directory per mode,
   shared by all programs, and compares both native runs with the JVM.
2. Builds three versions of one program (edit, then revert) into the same output
   with the same cache: inlined bodies, devirtualized calls, field layouts and
   static initializers change between the versions.

Usage: warm_cache.py --sb PATH --java-home PATH --work DIR [--programs A,B]
Exit status 0 when every run matched the JVM.
"""
import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

from run import MODES, directives

HERE = Path(__file__).resolve().parent

# @V marks the lines that differ between version 1 and version 2.
TEMPLATE = """
public class Edit {
    static int call(Base b) { return b.kind(); }
    public static void main(String[] args) {
        long sum = 0;
        Base[] items = { new Base(), new Sub() };
        for (int i = 0; i < 1000; i++) sum += Callee.helper(i) + call(items[i % 2]) + Callee.get(new Box()) + Callee.K;
        Box box = new Box();
        System.out.println("sum " + sum);
        System.out.println("box " + box.a + " " + box.b + " " + Callee.describe(box));
        System.out.println("static " + Callee.counter + " " + Callee.name() + " " + new Impl().text());
        System.out.println("iface " + ((Text) new Impl()).text() + " " + Callee.pick(new Other()));
    }
}
class Callee {
    static int counter;
    static { counter = @V{41|97}; }
    static final int K = @V{10|1000};
    static int helper(int i) { return @V{i + 1|i * 2 - 1}; }
    static int get(Box b) { return b.a; }
    static String name() { return @V{"first"|"second"}; }
    static String describe(Box b) { return @V{"a=" + b.a|"b=" + b.b}; }
    static String pick(Text t) { return t.text(); }
}
class Box { @V{int a = 3; int b = 4;|long pad = 9; int b = 40; int a = 30;} }
class Base { int kind() { return 1; } }
class Sub extends Base { @V{|@Override int kind() { return 100; }} }
interface Text { default String text() { return @V{"default"|"changed default"}; } }
class Impl implements Text { @V{|public String text() { return "impl override"; }} }
class Other implements Text { @V{public String text() { return "other"; }|} }
"""


def version(n):
    out, rest = [], TEMPLATE
    while "@V{" in rest:
        head, rest = rest.split("@V{", 1)
        depth, i = 1, 0
        while depth:
            depth += {"{": 1, "}": -1}.get(rest[i], 0)
            i += 1
        body, rest = rest[:i - 1], rest[i:]
        first, second, level = [], [], 0
        for k, ch in enumerate(body):
            level += {"{": 1, "}": -1}.get(ch, 0)
            if ch == "|" and level == 0:
                first, second = body[:k], body[k + 1:]
                break
        out.append(head + (first if n == 1 else second))
    return "".join(out) + rest


def run(cmd, env, cwd=None, timeout=900):
    p = subprocess.run(cmd, env=env, cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
    return p.stdout, p.stderr, p.returncode


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sb", required=True)
    ap.add_argument("--java-home", required=True)
    ap.add_argument("--work", required=True)
    ap.add_argument("--programs", default="")
    ap.add_argument("--modes", default="default,dev,release,javair-release")
    args = ap.parse_args()
    work = Path(args.work)
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    env = dict(os.environ)
    env["JAVA_HOME"] = args.java_home
    env["PATH"] = f"{args.java_home}/bin:" + env.get("PATH", "")
    env.pop("SPACEBOUND_CACHE_DIR", None)
    modes = args.modes.split(",")
    names = [n for n in args.programs.split(",") if n]
    results = []

    def build_and_run(mode, name, classes, flags, cache, exe, argv=()):
        b = run([args.sb, "build", *MODES[mode], *flags, "--cache-dir", str(cache), "-j", "6", "--jdk",
                 args.java_home, "--main-class", name, "-o", str(exe), str(classes)], env)
        if b[2] != 0:
            return None, (b[1] or b[0]).decode(errors="replace")[:200]
        return run([str(exe), *argv], env, cwd=str(exe.parent), timeout=200), ""

    expected = {}
    for name in names:
        d = directives(HERE / "src" / f"{name}.java")
        classes = work / "classes" / name
        classes.mkdir(parents=True)
        run([f"{args.java_home}/bin/javac", "--release", "21", "-d", str(classes), *d["javac-flags"],
             str(HERE / "src" / f"{name}.java")], env)
        expected[name] = run([f"{args.java_home}/bin/java", "-cp", str(classes), name, *d["args"]], env, cwd=str(work))
    for mode in modes:
        cache = work / f"cache-{mode}"
        for turn in ("first", "warm"):
            for name in names:
                d = directives(HERE / "src" / f"{name}.java")
                exe = work / "bin" / mode / name
                exe.parent.mkdir(parents=True, exist_ok=True)
                if exe.exists():
                    exe.unlink()
                got, err = build_and_run(mode, name, work / "classes" / name, d["sb-flags"], cache, exe, d["args"])
                ok = got == expected[name]
                results.append(ok)
                print(f"{name:<24} {mode:<15} {turn:<6} {'PASS' if ok else 'MISMATCH ' + err}", flush=True)
        # Edit and revert, same cache and output.
        classes = work / "edit" / mode
        exe = work / "bin" / mode / "Edit"
        exe.parent.mkdir(parents=True, exist_ok=True)
        for step, v in (("v1", 1), ("v2", 2), ("v1-again", 1)):
            shutil.rmtree(classes, ignore_errors=True)
            classes.mkdir(parents=True)
            (classes / "Edit.java").write_text(version(v))
            run([f"{args.java_home}/bin/javac", "--release", "21", "-d", str(classes), str(classes / "Edit.java")], env)
            want = run([f"{args.java_home}/bin/java", "-cp", str(classes), "Edit"], env)
            got, err = build_and_run(mode, "Edit", classes, [], cache, exe)
            ok = got == want
            results.append(ok)
            detail = "PASS" if ok else f"MISMATCH {err} jvm={want[0]!r} native={got[0] if got else None!r}"
            print(f"{'Edit ' + step:<24} {mode:<15} incr   {detail}", flush=True)
    print(f"summary: {sum(results)} pass, {len(results) - sum(results)} mismatch")
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
