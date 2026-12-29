#!/usr/bin/env python3
"""Summarize runs.jsonl from bench.py into Markdown tables and a JSON summary.

  summarize.py <runs.jsonl> [--json out.json] [--md out.md]

Groups by (workload, n, reachable, packaging, extra flags, scenario) and reports
median/min/max/p95 (when n >= 20) of wall time, plus medians of tree CPU, tree
peak RSS, compiler peak RSS, phase seconds, reuse counters and sizes.
"""
import argparse
import collections
import json
import math
import statistics

PHASES = ["toolchain", "fingerprint_before", "load", "reachability", "analyze", "layout", "stack_objects",
          "module_index", "module_generation", "codegen", "resources_and_launcher", "clang", "link",
          "fingerprint_after", "total", "clang_modules_sum", "pipeline_overlap"]


def med(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def stats(values):
    v = sorted(x for x in values if x is not None)
    if not v:
        return {}
    out = {"n": len(v), "median": statistics.median(v), "min": v[0], "max": v[-1]}
    if len(v) > 1:
        out["stdev"] = statistics.stdev(v)
        out["cv"] = out["stdev"] / statistics.fmean(v) if statistics.fmean(v) else 0
    if len(v) >= 20:
        out["p95"] = v[min(len(v) - 1, math.ceil(0.95 * len(v)) - 1)]
    return out


def key_of(r):
    return (r["workload"], r["n"], r.get("reachable", 1.0), r.get("packaging", "dir"), " ".join(r.get("extra", [])),
            r["scenario"])


def main():
    p = argparse.ArgumentParser()
    p.add_argument("runs")
    p.add_argument("--json")
    p.add_argument("--md")
    a = p.parse_args()
    groups = collections.OrderedDict()
    for line in open(a.runs):
        r = json.loads(line)
        groups.setdefault(key_of(r), []).append(r)
    summary = []
    for k, rs in groups.items():
        ok = [r for r in rs if r["exit"] == 0]
        s = {
            "workload": k[0], "n": k[1], "reachable": k[2], "packaging": k[3], "flags": k[4], "scenario": k[5],
            "runs": len(rs), "failures": len(rs) - len(ok),
            "wall_s": stats([r["wall_s"] for r in ok]),
            "cpu_s_median": med([r["cpu_s"] for r in ok]),
            "tree_rss_mb_median": med([r["tree_max_rss_bytes"] / 1e6 for r in ok]),
            "compiler_rss_mb_median": med([(r.get("stats") or {}).get("peak_rss_bytes", 0) / 1e6 for r in ok]),
            "phases_median": {ph: med([(r.get("seconds") or {}).get(ph) for r in ok]) for ph in PHASES},
            "classes": med([(r.get("stats") or {}).get("classes") for r in ok]),
            "classes_loaded": med([(r.get("stats") or {}).get("classes_loaded") for r in ok]),
            "methods_reachable": med([(r.get("stats") or {}).get("methods_reachable") for r in ok]),
            "modules_regenerated": med([(r.get("stats") or {}).get("modules_regenerated") for r in ok]),
            "modules_reused": med([(r.get("stats") or {}).get("modules_reused") for r in ok]),
            "objects_compiled": med([(r.get("stats") or {}).get("objects_compiled") for r in ok]),
            "ir_mb": med([((r.get("stats") or {}).get("ir_bytes_generated") or 0) / 1e6 for r in ok]),
            "clang_processes": med([(r.get("stats") or {}).get("clang_processes") for r in ok]),
            "binary_bytes": med([(r.get("size") or {}).get("bytes") for r in ok]),
            "stripped_bytes": med([(r.get("size") or {}).get("stripped_bytes") for r in ok]),
            "xz_bytes": med([(r.get("size") or {}).get("xz9_bytes") for r in ok]),
            "temp_peak_mb": med([(r.get("temp_peak_bytes") or 0) / 1e6 for r in ok]) if any(r.get("temp_peak_bytes") for r in ok) else None,
            "cache_mb": med([(r.get("cache_bytes") or 0) / 1e6 for r in ok]) if any(r.get("cache_bytes") for r in ok) else None,
            "output_matches_jvm": all(r.get("output_matches_jvm", True) for r in ok),
            "app_wall_median_s": med([((r.get("app") or {}).get("wall") or {}).get("median") for r in ok]),
            "app_rss_mb": med([((r.get("app") or {}).get("max_rss_bytes") or 0) / 1e6 for r in ok]) if any(r.get("app") for r in ok) else None,
            "loadavg_before_median": med([(r.get("loadavg_before") or [None])[0] for r in rs]),
            "miss_reasons": (ok[-1].get("stats") or {}).get("module_miss_reasons") if ok else None,
        }
        summary.append(s)
    if a.json:
        json.dump(summary, open(a.json, "w"), indent=1)
    lines = []
    lines.append("| workload | n | flags | scenario | runs | wall median s | min | max | p95 | cv | cpu s | tree RSS MB | regen/reused | objs | binary B | match |")
    lines.append("|---|---:|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---:|---:|---|")
    for s in summary:
        w = s["wall_s"]
        def f(x, d=3):
            return "" if x is None else (f"{x:.{d}f}" if isinstance(x, float) else str(x))
        name = s["workload"] + (f" r{s['reachable']}" if s["reachable"] != 1.0 else "") + (" jar" if s["packaging"] == "jar" else "")
        lines.append(
            f"| {name} | {s['n']} | {s['flags'] or '-'} | {s['scenario']} | {s['runs']}"
            + (f" ({s['failures']} failed)" if s["failures"] else "")
            + f" | {f(w.get('median'))} | {f(w.get('min'))} | {f(w.get('max'))} | {f(w.get('p95'))} | {f(w.get('cv'), 2)}"
            f" | {f(s['cpu_s_median'], 2)} | {f(s['tree_rss_mb_median'], 0)} | {f(s['modules_regenerated'], 0)}/{f(s['modules_reused'], 0)}"
            f" | {f(s['objects_compiled'], 0)} | {f(s['binary_bytes'], 0)} | {'yes' if s['output_matches_jvm'] else 'NO'} |")
    lines.append("")
    lines.append("Phase medians (seconds):")
    lines.append("")
    lines.append("| workload | n | flags | scenario | " + " | ".join(PHASES) + " |")
    lines.append("|---|---:|---|---|" + "---:|" * len(PHASES))
    for s in summary:
        name = s["workload"] + (f" r{s['reachable']}" if s["reachable"] != 1.0 else "") + (" jar" if s["packaging"] == "jar" else "")
        cells = []
        for ph in PHASES:
            v = s["phases_median"].get(ph)
            cells.append("" if v is None else f"{v:.3f}")
        lines.append(f"| {name} | {s['n']} | {s['flags'] or '-'} | {s['scenario']} | " + " | ".join(cells) + " |")
    text = "\n".join(lines) + "\n"
    if a.md:
        open(a.md, "w").write(text)
    print(text)


if __name__ == "__main__":
    main()
