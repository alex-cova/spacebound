#!/usr/bin/env python3
"""Aggregate a macOS `sample` call graph into inclusive and self sample counts.

  sample_tree.py <sample.txt> [--binary spacebound] [--top 60] [--exclude-idle]

Inclusive counts are counted once per path (recursion does not double count).
Self counts are node counts minus their children. Idle frames (waits, reads on
pipes) can be excluded so the table reflects CPU work.
"""
import argparse
import collections
import re

LINE = re.compile(r"^(?P<indent>[ +!:|]*)(?P<count>\d+) (?P<sym>.+?)  \(in (?P<bin>[^)]+)\)")
IDLE = ("__psynch_cvwait", "__workq_kernreturn", "__ulock_wait", "mach_msg2_trap", "__psynch_mutexwait",
        "read", "__semwait_signal", "kevent", "__wait4", "poll", "select")


def parse(path):
    """Yield (depth, count, symbol, binary) for the call graph section."""
    in_graph = False
    with open(path, errors="replace") as f:
        for line in f:
            if line.startswith("Call graph:"):
                in_graph = True
                continue
            if in_graph and (line.startswith("Total number in stack") or line.startswith("Sort by top of stack")
                             or line.startswith("Binary Images")):
                break
            if not in_graph:
                continue
            m = LINE.match(line.rstrip("\n"))
            if not m:
                continue
            indent = len(m.group("indent"))
            sym = re.sub(r"\s+\+ \d+.*$", "", m.group("sym")).strip()
            sym = re.sub(r"\s+\[0x[0-9a-f]+.*$", "", sym)
            yield indent, int(m.group("count")), sym, m.group("bin")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("sample")
    p.add_argument("--binary", default="spacebound")
    p.add_argument("--top", type=int, default=60)
    p.add_argument("--exclude-idle", action="store_true")
    a = p.parse_args()
    nodes = list(parse(a.sample))
    inclusive = collections.Counter()
    self_counts = collections.Counter()
    total = 0
    stack = []  # (indent, sym, count)
    # children sum per node index
    child_sum = [0] * len(nodes)
    parents = [-1] * len(nodes)
    st = []
    for i, (indent, count, sym, binary) in enumerate(nodes):
        while st and nodes[st[-1]][0] >= indent:
            st.pop()
        parents[i] = st[-1] if st else -1
        if parents[i] >= 0:
            child_sum[parents[i]] += count
        st.append(i)
    # Walk again keeping the path for "count once per path".
    st = []
    idle_total = 0
    for i, (indent, count, sym, binary) in enumerate(nodes):
        while st and nodes[st[-1]][0] >= indent:
            st.pop()
        path_syms = {nodes[j][2] for j in st}
        self_c = count - child_sum[i]
        if self_c > 0:
            if sym.startswith(IDLE) or sym in IDLE:
                idle_total += self_c
            else:
                self_counts[(sym, binary)] += self_c
                total += self_c
        if sym not in path_syms:
            inclusive[(sym, binary)] += count
        st.append(i)
    print(f"non-idle self samples: {total}; idle self samples: {idle_total}")
    print("\nTop self (non-idle):")
    for (sym, binary), c in self_counts.most_common(a.top):
        print(f"{c:8d} {100 * c / max(total, 1):5.1f}%  {sym[:110]}  [{binary}]")
    print(f"\nTop inclusive frames in {a.binary} (counted once per path; includes idle descendants):")
    rows = [((s, b), c) for (s, b), c in inclusive.items() if b == a.binary]
    rows.sort(key=lambda x: -x[1])
    for (sym, binary), c in rows[:a.top]:
        print(f"{c:8d}  {sym[:140]}")


if __name__ == "__main__":
    main()
