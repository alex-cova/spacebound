#!/usr/bin/env python3
"""Run a command and sample the resident set size of its main process and of
all its descendants every 100 ms. Writes a JSON timeline and prints peaks.

  rss_timeline.py <out.json> -- <command...>

Main-process RSS is the compiler itself; descendant RSS is mostly clang/ld.
Samples come from `ps -A -o pid=,ppid=,rss=` (KiB), so they are approximate.
"""
import json
import subprocess
import sys
import time


def cpu_seconds(text):
    # ps `time`: [[dd-]hh:]mm:ss.ss
    days = 0
    if "-" in text:
        d, text = text.split("-", 1)
        days = int(d)
    parts = [float(x) for x in text.split(":")]
    secs = 0.0
    for x in parts:
        secs = secs * 60 + x
    return days * 86400 + secs


def tree_rss(root):
    out = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,rss=,time="], stdout=subprocess.PIPE, text=True).stdout
    children, rss, cpu = {}, {}, {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) != 4:
            continue
        pid, ppid, kb = map(int, parts[:3])
        children.setdefault(ppid, []).append(pid)
        rss[pid] = kb
        cpu[pid] = cpu_seconds(parts[3])
    main = rss.get(root, 0)
    tree_rss.main_cpu = cpu.get(root, getattr(tree_rss, "main_cpu", 0.0))
    total, count, stack = 0, 0, list(children.get(root, []))
    while stack:
        pid = stack.pop()
        total += rss.get(pid, 0)
        count += 1
        stack.extend(children.get(pid, []))
    return main, total, count


def main():
    if "--" not in sys.argv:
        raise SystemExit(__doc__)
    i = sys.argv.index("--")
    out_path, cmd = sys.argv[1], sys.argv[i + 1:]
    t0 = time.perf_counter()
    p = subprocess.Popen(cmd)
    samples = []
    while p.poll() is None:
        main_kb, desc_kb, n = tree_rss(p.pid)
        samples.append({"t": round(time.perf_counter() - t0, 3), "main_mb": main_kb / 1024,
                        "descendants_mb": desc_kb / 1024, "descendants": n,
                        "main_cpu_s": getattr(tree_rss, "main_cpu", 0.0)})
        time.sleep(0.1)
    wall = time.perf_counter() - t0
    json.dump({"cmd": cmd, "exit": p.returncode, "wall_s": wall, "samples": samples}, open(out_path, "w"))
    peak_main = max((s["main_mb"] for s in samples), default=0)
    peak_tree = max((s["main_mb"] + s["descendants_mb"] for s in samples), default=0)
    peak_children = max((s["descendants"] for s in samples), default=0)
    main_cpu = max((s["main_cpu_s"] for s in samples), default=0)
    print(f"exit {p.returncode} wall {wall:.2f}s peak main {peak_main:.0f} MB peak tree {peak_tree:.0f} MB "
          f"max descendants {peak_children} main-process cpu >= {main_cpu:.1f}s (last sample)")


if __name__ == "__main__":
    main()
