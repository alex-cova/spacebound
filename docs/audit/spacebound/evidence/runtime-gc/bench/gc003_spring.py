#!/usr/bin/env python3
# Sums up the young collections of many programs (SPACEBOUND_GC_LOG=2 stderr,
# concatenated). Used by gc003.sh for the fixtures/spring programs.
# Usage: gc003_spring.py <label> <stderr file>
import re
import statistics
import sys

label, text = sys.argv[1], open(sys.argv[2], errors='replace').read()
kinds = dict(re.findall(r'gc (\d+): (young|full),', text))
young = [float(x) for x in re.findall(r'gc \d+: young, .*?([0-9.]+) ms', text)]
phases = {}
# Cycle numbers restart in every program, so pair each phase line with the
# summary line just before it.
for kind, body in re.findall(r'gc \d+: (young|full),[^\n]*\n[^\n]*gc \d+ phases:([^\n]*)', text):
    if kind == 'young':
        for name, ms in re.findall(r' (\w+) ([0-9.]+)', body):
            phases.setdefault(name, []).append(float(ms))
med = lambda v: statistics.median(v) if v else 0.0
total = sum(young)
share = f"{100 * sum(phases.get('rescan', [0.0])) / total:.1f}%" if total else "-"
print(f"{label:34} young={len(young)} young_total_ms={total:.1f} young_median_ms={med(young):.3f}"
      f" rescan_share_of_total={share}")
if phases:
    print(f"{'':34} young phases (median ms): " + " ".join(f"{k}={med(v):.3f}" for k, v in phases.items()))
    print(f"{'':34} young phases (total ms): " + " ".join(f"{k}={sum(v):.1f}" for k, v in phases.items()))
