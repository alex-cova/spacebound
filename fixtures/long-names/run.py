#!/usr/bin/env python3
"""Compile LongNames.java, rename its placeholder names to 600 characters in every
class file, and compare the JVM with Spacebound builds of the resulting jar.

Usage: run.py --sb /path/to/spacebound --java-home /path/to/jdk21 --work DIR
Exit status 0 when every build and run matched, 1 otherwise.
"""
import argparse
import os
import shutil
import struct
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
NAMES = {b"ZzParam": b"P" * 600, b"ZzIface": b"I" * 600, b"ZzEnum": b"E" * 600, b"ZzConst": b"C" * 600, b"ZzMethod": b"m" * 600,
         b"ZzField": b"f" * 600, b"ZzOuter": b"O" * 600}
MODES = [("default", []), ("release", ["--release"]), ("javair-release", ["--java-ir", "--release"]),
         ("full", ["--reflection=full", "--experimental-reflection"]), ("app", ["--reflection=app"]), ("dev-full", ["--dev", "--reflection=full", "--experimental-reflection"])]


def rename(data):
    count = struct.unpack(">H", data[8:10])[0]
    out, i, n = bytearray(data[:10]), 10, 1
    sizes = {3: 4, 4: 4, 5: 8, 6: 8, 7: 2, 8: 2, 9: 4, 10: 4, 11: 4, 12: 4, 15: 3, 16: 2, 17: 4, 18: 4, 19: 2, 20: 2}
    while n < count:
        tag = data[i]
        if tag == 1:
            length = struct.unpack(">H", data[i + 1:i + 3])[0]
            text = data[i + 3:i + 3 + length]
            for short, long in NAMES.items():
                text = text.replace(short, long)
            out += bytes([1]) + struct.pack(">H", len(text)) + text
            i += 3 + length
        else:
            size = sizes[tag]
            out += data[i:i + 1 + size]
            i += 1 + size
            if tag in (5, 6):
                n += 1
        n += 1
    out += data[i:]
    return bytes(out)


def run(cmd, env, timeout=120):
    p = subprocess.run(cmd, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
    return p.stdout, p.stderr, p.returncode


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sb", required=True)
    ap.add_argument("--java-home", required=True)
    ap.add_argument("--work", required=True)
    args = ap.parse_args()
    work = Path(args.work)
    shutil.rmtree(work, ignore_errors=True)
    classes = work / "classes"
    classes.mkdir(parents=True)
    env = dict(os.environ)
    env["JAVA_HOME"] = args.java_home
    env["PATH"] = f"{args.java_home}/bin:" + env.get("PATH", "")
    subprocess.run([f"{args.java_home}/bin/javac", "--release", "21", "-d", str(classes), str(HERE / "LongNames.java")],
                   check=True, env=env)
    jar = work / "long.jar"
    with zipfile.ZipFile(jar, "w") as z:
        for f in sorted(classes.glob("*.class")):
            data = rename(f.read_bytes())
            name = f.stem.encode()
            for short, long in NAMES.items():
                name = name.replace(short, long)
            z.writestr(name.decode() + ".class", data)
    jout, jerr, jcode = run([f"{args.java_home}/bin/java", "-cp", str(jar), "LongNames"], env)
    (work / "jvm.stdout").write_bytes(jout)
    (work / "jvm.stderr").write_bytes(jerr)
    failed = 0
    for mode, flags in MODES:
        exe = work / f"prog-{mode}"
        b = run([args.sb, "build", *flags, "--no-cache", "-j", "6", "--jdk", args.java_home,
                 "--main-class", "LongNames", "-o", str(exe), str(jar)], env, 900)
        if b[2] != 0:
            print(f"{mode}: BUILD-FAIL {(b[1] or b[0]).decode(errors='replace')[:300]}")
            failed += 1
            continue
        nout, nerr, ncode = run([str(exe)], env)
        (work / f"{mode}.stdout").write_bytes(nout)
        (work / f"{mode}.stderr").write_bytes(nerr)
        if (nout, nerr, ncode) == (jout, jerr, jcode):
            print(f"{mode}: PASS")
        else:
            failed += 1
            a, b_ = jout.decode(errors="replace").splitlines(), nout.decode(errors="replace").splitlines()
            diff = next((f"line {i + 1}: jvm={x[:200]!r} native={y[:200]!r}"
                         for i, (x, y) in enumerate(zip(a, b_)) if x != y), f"lines jvm={len(a)} native={len(b_)}")
            print(f"{mode}: MISMATCH exit {jcode}/{ncode} {diff}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
