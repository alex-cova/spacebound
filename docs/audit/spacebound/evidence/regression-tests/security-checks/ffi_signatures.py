#!/usr/bin/env python3
"""Compare the runtime functions that code generation declares with their C
definitions.

    ffi_signatures.py REPO RUNTIME.ll

RUNTIME.ll is `clang -S -emit-llvm` of runtime/spacebound_runtime.c. The
declarations are the string literals `declare ...` in Sources/Codegen that have
no interpolation. LLVM and the linker do not compare them, so a mismatch would
go unnoticed.
"""
import glob
import re
import sys

repo, ir = sys.argv[1], sys.argv[2]
ATTRIBUTES = re.compile(
    r"\b(noundef|nonnull|signext|zeroext|noalias|nocapture|readonly|writeonly|returned|dso_local|local_unnamed_addr"
    r"|unnamed_addr|hidden|internal|private|weak|linkonce_odr|noreturn|nounwind|immarg|range\([^)]*\)"
    r"|captures\([^)]*\)|align \d+|dereferenceable(_or_null)?\(\d+\)|#\d+)")
LINE = re.compile(r"^(?:declare|define)\s+(.*?)@([A-Za-z0-9_.$]+)\s*\((.*)\)")


def signature(line):
    found = LINE.match(line)
    if not found:
        return None
    head, name, params = found.groups()
    result = ATTRIBUTES.sub("", head).split()
    types = []
    for param in filter(None, (p.strip() for p in params.split(","))):
        words = ATTRIBUTES.sub("", param).split()
        types.append(words[0] if words else "?")
    return name, result[-1] if result else "?", tuple(types)


defined = {}
for line in open(ir):
    if line.startswith(("define", "declare")):
        entry = signature(line.rstrip())
        if entry and line.startswith("define"):
            defined[entry[0]] = entry[1:]

declared = {}
literal = re.compile(r'"(declare [^"\\]*@spacebound_[^"\\]*\([^"\\]*\)[^"\\]*)"')
for path in glob.glob(repo + "/Sources/Codegen/*.swift"):
    for number, line in enumerate(open(path), 1):
        for text in literal.findall(line):
            entry = signature(text)
            if entry:
                declared.setdefault(entry[0], set()).add((entry[1:], "%s:%d" % (path[len(repo) + 1:], number)))

checked = missing = mismatched = 0
for name, variants in sorted(declared.items()):
    if name not in defined:
        missing += 1
        continue
    checked += 1
    for shape, where in sorted(variants):
        if shape != defined[name]:
            mismatched += 1
            print("MISMATCH %s: declared %s%s at %s, defined %s%s" % (name, shape[0], shape[1], where, *defined[name]))
print("%d names declared by literal strings, %d compared with a definition, %d not defined in this file, %d mismatches"
      % (len(declared), checked, missing, mismatched))
