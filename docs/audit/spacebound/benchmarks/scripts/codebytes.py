#!/usr/bin/env python3
"""Sum Code attribute lengths (bytecode bytes) and count methods and
instructions-ish in a directory of class files. Used to relate IR and machine
code size to the size of the input bytecode.

  codebytes.py <classes-dir> [--top 5]
"""
import argparse
import os
import struct


def parse(path):
    data = open(path, "rb").read()
    pos = 8
    (count,) = struct.unpack_from(">H", data, pos); pos += 2
    utf8 = {}
    i = 1
    while i < count:
        tag = data[pos]; pos += 1
        if tag == 1:
            (n,) = struct.unpack_from(">H", data, pos); pos += 2
            utf8[i] = data[pos:pos + n].decode("utf-8", "replace"); pos += n
        elif tag in (3, 4): pos += 4
        elif tag in (5, 6): pos += 8; i += 1
        elif tag in (7, 8, 16, 19, 20): pos += 2
        elif tag in (9, 10, 11, 12, 17, 18): pos += 4
        elif tag == 15: pos += 3
        else: raise ValueError(f"tag {tag}")
        i += 1
    pos += 6
    (ni,) = struct.unpack_from(">H", data, pos); pos += 2 + 2 * ni

    def skip_attrs(pos):
        (na,) = struct.unpack_from(">H", data, pos); pos += 2
        for _ in range(na):
            (_, ln) = struct.unpack_from(">HI", data, pos); pos += 6 + ln
        return pos

    (nf,) = struct.unpack_from(">H", data, pos); pos += 2
    for _ in range(nf):
        pos += 6
        pos = skip_attrs(pos)
    (nm,) = struct.unpack_from(">H", data, pos); pos += 2
    methods = []
    for _ in range(nm):
        _, name_i, desc_i = struct.unpack_from(">HHH", data, pos); pos += 6
        (na,) = struct.unpack_from(">H", data, pos); pos += 2
        code_len = 0
        for _ in range(na):
            (ai, ln) = struct.unpack_from(">HI", data, pos)
            if utf8.get(ai) == "Code":
                (code_len,) = struct.unpack_from(">I", data, pos + 6 + 4)
            pos += 6 + ln
        methods.append((utf8.get(name_i, "?") + utf8.get(desc_i, ""), code_len))
    return len(data), methods


def main():
    p = argparse.ArgumentParser()
    p.add_argument("dir")
    p.add_argument("--top", type=int, default=5)
    a = p.parse_args()
    files = bytes_total = code_total = nmethods = 0
    biggest = []
    for root, _d, names in os.walk(a.dir):
        for n in names:
            if not n.endswith(".class"):
                continue
            size, methods = parse(os.path.join(root, n))
            files += 1
            bytes_total += size
            for m, c in methods:
                if c:
                    nmethods += 1
                    code_total += c
                    biggest.append((c, n, m))
    biggest.sort(reverse=True)
    print(f"{files} class files, {bytes_total} bytes, {nmethods} methods with code, {code_total} bytecode bytes")
    for c, n, m in biggest[:a.top]:
        print(f"  {c:7d}  {n} {m}")


if __name__ == "__main__":
    main()
