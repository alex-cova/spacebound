#!/usr/bin/env python3
"""Write a jar from a directory, and damage one entry's compressed bytes.

    zipgen.py JAR DIR [ENTRY]

The entries are deflated. With ENTRY, the first byte of its deflate stream is
set to 0x07 (a reserved block type), so no reader can inflate it.
"""
import os
import sys
import zipfile

jar, root = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(jar, "w", zipfile.ZIP_DEFLATED) as out:
    for folder, _, files in sorted(os.walk(root)):
        for name in sorted(files):
            path = os.path.join(folder, name)
            out.write(path, os.path.relpath(path, root))
if len(sys.argv) > 3:
    with zipfile.ZipFile(jar) as archive:
        info = archive.getinfo(sys.argv[3])
    with open(jar, "r+b") as raw:
        raw.seek(info.header_offset + 26)
        name_length = int.from_bytes(raw.read(2), "little")
        extra_length = int.from_bytes(raw.read(2), "little")
        raw.seek(info.header_offset + 30 + name_length + extra_length)
        raw.write(b"\x07")
