#!/usr/bin/env python3
"""Why is a JDK class compiled again for a second program?

  ir_reuse.py --sb SPACEBOUND --jdk HOME --classes DIR --main A --main B --work DIR

Builds each main class into its own empty cache through the clangcap wrapper,
which keeps every IR module, then compares the modules of the same class and
reports what differs.
"""
import argparse
import collections
import os
import re
import shutil
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent


def build(a, main):
    work = a.work / main
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    env = dict(os.environ, CLANGCAP_DIR=str(work / "cap"), CLANGCAP_IR="1")
    subprocess.run([a.sb, "build", "--clang", HERE / "clangcap", "--jdk", a.jdk, "--main-class", main,
                    "--cache-dir", work / "cache", "-o", work / "out", a.classes],
                   env=env, check=True, stdout=subprocess.DEVNULL)
    return {p.name: p.read_text(errors="replace") for p in (work / "cap/ll").glob("*.ll")}


def functions(text):
    return set(re.findall(r"^define [^@]*@([\w.$\"-]+)\(", text, re.MULTILINE))


def bodies(text):
    out = {}
    for block in re.split(r"(?m)^(?=define )", text):
        match = re.match(r"define [^@]*@([\w.$\"-]+)\(", block)
        if match:
            out[match.group(1)] = block[:block.find("\n}\n") + 3]
    return out


def table_shape(text):
    """Vtable and metadata initializers, which carry whole-program numbering."""
    return [line for line in text.splitlines() if re.match(r"@[\w.$]*vtable|@sb_vt|@[\w.$]+ = .*constant \[\d+ x ptr\]", line)]


def classify(x, y):
    fx, fy = functions(x), functions(y)
    reasons = []
    if fx != fy:
        reasons.append("different methods")
    bx, by = bodies(x), bodies(y)
    changed = [f for f in fx & fy if bx.get(f) != by.get(f)]
    if changed:
        # Do the bodies differ only in integer constants (slot numbers)?
        strip = lambda s: re.sub(r"\b\d+\b", "N", s)
        if all(strip(bx[f]) == strip(by[f]) for f in changed):
            reasons.append("numbers in shared method bodies")
        else:
            reasons.append("code in shared method bodies")
    if table_shape(x) != table_shape(y):
        reasons.append("tables")
    if not reasons:
        strip = lambda s: re.sub(r"\b\d+\b", "N", s)
        reasons.append("numbers only" if strip(x) == strip(y) else "other data")
    return " + ".join(reasons)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--sb", required=True, type=Path)
    p.add_argument("--jdk", required=True)
    p.add_argument("--classes", required=True, type=Path)
    p.add_argument("--main", required=True, action="append")
    p.add_argument("--work", required=True, type=Path)
    a = p.parse_args()
    first, second = (build(a, m) for m in a.main[:2])
    common = sorted(set(first) & set(second))
    jdk = [n for n in common if re.match(r"(java|javax|jdk|sun|com_sun)", n)]
    same = [n for n in jdk if first[n] == second[n]]
    print("modules: %s=%d %s=%d, JDK in both=%d, identical=%d (%.0f%%)" % (
        a.main[0], len(first), a.main[1], len(second), len(jdk), len(same), 100 * len(same) / max(1, len(jdk))))
    reasons = collections.Counter()
    size = collections.Counter()
    examples = {}
    for name in jdk:
        if first[name] == second[name]:
            continue
        why = classify(first[name], second[name])
        reasons[why] += 1
        size[why] += len(second[name])
        examples.setdefault(why, name)
    for why, count in reasons.most_common():
        print("  %4d modules, %6.1f MB: %s (e.g. %s)" % (count, size[why] / 1e6, why, examples[why]))
    print("identical JDK IR: %.1f MB of %.1f MB" % (
        sum(len(second[n]) for n in same) / 1e6, sum(len(second[n]) for n in jdk) / 1e6))
    ceilings(jdk, first, second)


def normalized(text):
    """Slot numbers, label numbers and lengths of strings replaced by N."""
    return re.sub(r"\b\d+\b|(?<=[A-Za-z])\d+\b", "N", text)


def ceilings(jdk, first, second):
    """Upper bounds of what reuse could reach, as shares of the second program's IR."""
    total = sum(len(second[n]) for n in jdk)
    stable_numbers = sum(len(second[n]) for n in jdk if normalized(first[n]) == normalized(second[n]))
    method_total = method_same = method_normal = 0
    for name in jdk:
        a, b = bodies(first[name]), bodies(second[name])
        for function, text in b.items():
            method_total += len(text)
            method_same += len(text) if a.get(function) == text else 0
            method_normal += len(text) if function in a and normalized(a[function]) == normalized(text) else 0
    print("at most, with numbers stable across programs: %.0f%% of JDK IR identical" % (100 * stable_numbers / total))
    print("at most, with one object per method: %.0f%% of method IR identical, %.0f%% with numbers stable too" % (
        100 * method_same / method_total, 100 * method_normal / method_total))


if __name__ == "__main__":
    main()
