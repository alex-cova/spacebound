#!/usr/bin/env python3
"""Compare the IR that two builds generated.

    compare-ir.py <cache-dir-a> <cache-dir-b>

Each cache directory must hold the module index of one build. The object
digest of a module is a digest of its LLVM IR and of how Clang compiles it,
so equal digests mean that a change to the compiler left the IR as it was.
Exit status 1 if a module differs or is in only one of them.
"""
import pathlib
import sys


def modules(cache):
    found = {}
    for path in pathlib.Path(cache, "module-index", "v2").glob("*.txt"):
        for line in path.read_text().splitlines():
            fields = line.split("\t")
            if fields[0] == "mod":
                found[fields[1]] = fields[4]
    return found


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    a, b = modules(sys.argv[1]), modules(sys.argv[2])
    if not a or not b:
        sys.exit("no module index in " + (sys.argv[1] if not a else sys.argv[2]))
    differing = sorted(name for name in a.keys() & b.keys() if a[name] != b[name])
    only = sorted(a.keys() ^ b.keys())
    print(f"{len(a)} and {len(b)} modules, {len(differing)} differ, {len(only)} only in one")
    for name in (differing + only)[:20]:
        print("  " + name)
    sys.exit(1 if differing or only else 0)


if __name__ == "__main__":
    main()
