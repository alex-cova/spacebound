#!/usr/bin/env python3
"""Print the direct children (aggregated by symbol) of every occurrence of a
frame in a macOS `sample` call graph.

  sample_children.py <sample.txt> "<frame substring>" [--depth 1]
"""
import argparse
import collections
import re

LINE = re.compile(r"^(?P<indent>[ +!:|]*)(?P<count>\d+) (?P<sym>.+?)  \(in (?P<bin>[^)]+)\)")


def nodes(path):
    in_graph = False
    for line in open(path, errors="replace"):
        if line.startswith("Call graph:"):
            in_graph = True
            continue
        if in_graph and (line.startswith("Total number in stack") or line.startswith("Sort by top of stack")
                         or line.startswith("Binary Images")):
            break
        if not in_graph:
            continue
        m = LINE.match(line.rstrip("\n"))
        if m:
            sym = re.sub(r"\s+\+ \d+.*$", "", m.group("sym")).strip()
            yield len(m.group("indent")), int(m.group("count")), sym


def main():
    p = argparse.ArgumentParser()
    p.add_argument("sample")
    p.add_argument("frame")
    p.add_argument("--depth", type=int, default=1)
    a = p.parse_args()
    ns = list(nodes(a.sample))
    total = 0
    children = collections.Counter()
    i = 0
    while i < len(ns):
        indent, count, sym = ns[i]
        if a.frame in sym:
            total += count
            j = i + 1
            child_indents = None
            while j < len(ns) and ns[j][0] > indent:
                if child_indents is None:
                    child_indents = ns[j][0]
                if ns[j][0] == child_indents:
                    children[ns[j][2]] += ns[j][1]
                j += 1
            i = j
            continue
        i += 1
    print(f"{total} samples in frames matching {a.frame!r}")
    accounted = 0
    for sym, c in children.most_common(40):
        accounted += c
        print(f"{c:8d} {100 * c / max(total, 1):5.1f}%  {sym[:150]}")
    print(f"{total - sum(children.values()):8d} {100 * (total - sum(children.values())) / max(total, 1):5.1f}%  (self)")


if __name__ == "__main__":
    main()
