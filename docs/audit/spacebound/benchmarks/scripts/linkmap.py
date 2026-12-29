#!/usr/bin/env python3
"""Attribute a Mach-O executable's size to Spacebound components from an ld64
link map (-Wl,-map,FILE; see clangcap).

  linkmap.py <link.map> [--json out.json] [--top 25]

Object categories:
  app       modules of classes from the program's inputs
  jdk       modules of java/javax/jdk/sun/com.sun classes (compiled JDK bytecode)
  runtime   spacebound_runtime.o (the C runtime, compiled per build)
  launcher  _launcher.o (main, class tables, resource image)
  system    libSystem/libcompression stubs and linker-synthesized data
Symbols are attributed to a section by address. Dead-stripped symbols are
reported separately (what -dead_strip removed, by category).
"""
import argparse
import bisect
import collections
import json
import os
import re

JDK_PREFIXES = ("java_", "javax_", "jdk_", "sun_", "com_sun_")


def category(path):
    base = os.path.basename(path)
    if base == "spacebound_runtime.o":
        return "runtime"
    if base == "_launcher.o":
        return "launcher"
    if path == "linker synthesized" or ".tbd" in path or ".dylib" in path or base.endswith(".tbd"):
        return "system"
    if base.endswith(".a") or "(" in base:
        return "library-archive"
    if base.startswith(JDK_PREFIXES):
        return "jdk"
    return "app"


def module_name(path):
    base = os.path.basename(path)
    return re.sub(r"-[0-9a-f]{16}\.o$", "", base)


def symbol_kind(name):
    n = name.lstrip("_")
    for prefix, kind in [
        ("sb_refl", "reflection tables"), ("sb_rfl", "reflection tables"), (".rf", "reflection strings"),
        ("sb_vc_", "interface-call stubs"), ("sb_gcrefs", "gc maps"), ("sb_line", "line tables"),
        ("sb_method", "method table"), ("sb_place", "method table"), ("sb_unit", "method table"),
        (".lit", "string literals"), (".excmsg", "exception messages"), (".cls", "class names"),
        (".str", "strings"), ("sb_", "code+metadata"), ("spacebound_", "runtime"),
    ]:
        if n.startswith(prefix):
            return kind
    if name.startswith("ltmp") or name.startswith("l_"):
        return "local labels"
    return "other"


def parse(path):
    objects, sections, symbols, dead = {}, [], [], []
    mode = None
    obj_re = re.compile(r"^\[\s*(\d+)\]\s+(.*)$")
    sec_re = re.compile(r"^(0x[0-9A-Fa-f]+)\s+(0x[0-9A-Fa-f]+)\s+(\S+)\s+(\S+)")
    sym_re = re.compile(r"^(0x[0-9A-Fa-f]+)\s+(0x[0-9A-Fa-f]+)\s+\[\s*(\d+)\]\s+(.*)$")
    dead_re = re.compile(r"^<<dead>>\s+(0x[0-9A-Fa-f]+)\s+\[\s*(\d+)\]\s+(.*)$")
    with open(path, errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("# Object files:"):
                mode = "obj"; continue
            if line.startswith("# Sections:"):
                mode = "sec"; continue
            if line.startswith("# Symbols:"):
                mode = "sym"; continue
            if line.startswith("# Dead Stripped Symbols:"):
                mode = "dead"; continue
            if line.startswith("#"):
                continue
            if mode == "obj":
                m = obj_re.match(line)
                if m:
                    objects[int(m.group(1))] = m.group(2)
            elif mode == "sec":
                m = sec_re.match(line)
                if m:
                    sections.append((int(m.group(1), 16), int(m.group(2), 16), m.group(3), m.group(4)))
            elif mode == "sym":
                m = sym_re.match(line)
                if m:
                    symbols.append((int(m.group(1), 16), int(m.group(2), 16), int(m.group(3)), m.group(4)))
            elif mode == "dead":
                m = dead_re.match(line)
                if m:
                    dead.append((int(m.group(1), 16), int(m.group(2)), m.group(3)))
    return objects, sections, symbols, dead


def main():
    p = argparse.ArgumentParser()
    p.add_argument("map")
    p.add_argument("--json")
    p.add_argument("--top", type=int, default=25)
    a = p.parse_args()
    objects, sections, symbols, dead = parse(a.map)
    sections.sort()
    starts = [s[0] for s in sections]

    def section_of(addr):
        i = bisect.bisect_right(starts, addr) - 1
        if i >= 0 and addr < sections[i][0] + sections[i][1]:
            return f"{sections[i][2]},{sections[i][3]}"
        return "?"

    by_cat_sec = collections.Counter()
    by_cat = collections.Counter()
    by_sec = collections.Counter()
    by_obj = collections.Counter()
    by_kind = collections.Counter()
    sym_sizes = []
    for addr, size, fi, name in symbols:
        obj = objects.get(fi, "?")
        cat = category(obj)
        sec = section_of(addr)
        by_cat_sec[(cat, sec)] += size
        by_cat[cat] += size
        by_sec[sec] += size
        by_obj[module_name(obj)] += size
        by_kind[(cat, sec, symbol_kind(name))] += size
        sym_sizes.append((size, name, module_name(obj), sec))
    dead_by_cat = collections.Counter()
    for size, fi, name in dead:
        dead_by_cat[category(objects.get(fi, "?"))] += size
    total_sections = sum(s[1] for s in sections)
    print(f"sections total (vm size of linked sections): {total_sections:,} bytes")
    print("\nSections:")
    for addr, size, seg, sect in sorted(sections, key=lambda s: -s[1]):
        print(f"  {seg},{sect:<24} {size:>14,}")
    print("\nBy component (symbol bytes):")
    total_sym = sum(by_cat.values())
    for cat, size in by_cat.most_common():
        print(f"  {cat:<16} {size:>14,}  {100 * size / max(total_sym, 1):5.1f}%")
    print("\nComponent x section:")
    for (cat, sec), size in sorted(by_cat_sec.items(), key=lambda x: -x[1])[:40]:
        print(f"  {cat:<16} {sec:<30} {size:>14,}")
    print("\nComponent x section x symbol kind (top 40):")
    for (cat, sec, kind), size in sorted(by_kind.items(), key=lambda x: -x[1])[:40]:
        print(f"  {cat:<10} {sec:<28} {kind:<22} {size:>12,}")
    print(f"\nTop {a.top} objects:")
    for name, size in by_obj.most_common(a.top):
        print(f"  {size:>12,}  {name}")
    print(f"\nTop {a.top} symbols:")
    for size, name, obj, sec in sorted(sym_sizes, reverse=True)[:a.top]:
        print(f"  {size:>12,}  {sec:<24} {obj:<40} {name[:90]}")
    print("\nDead-stripped bytes by component:")
    for cat, size in dead_by_cat.most_common():
        print(f"  {cat:<16} {size:>14,}")
    if a.json:
        json.dump({
            "sections": [{"segment": s[2], "section": s[3], "bytes": s[1]} for s in sections],
            "by_component": dict(by_cat),
            "by_component_section": {f"{c}|{s}": v for (c, s), v in by_cat_sec.items()},
            "by_kind": {f"{c}|{s}|{k}": v for (c, s, k), v in by_kind.items()},
            "top_objects": by_obj.most_common(200),
            "top_symbols": [{"bytes": s, "name": n, "object": o, "section": sec}
                            for s, n, o, sec in sorted(sym_sizes, reverse=True)[:200]],
            "dead_stripped_by_component": dict(dead_by_cat),
        }, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
