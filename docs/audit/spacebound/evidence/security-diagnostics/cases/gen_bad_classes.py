#!/usr/bin/env python3
"""Write small hand-assembled class files with bytecode that javac never
emits (stack underflow, wild branch, bad handler, bad constant index, ...),
to check that the compiler's verifier rejects them with a diagnostic rather
than crashing or producing a binary. One class per directory, each with a
`public static void main(String[])` so it can be the main class.

Usage: gen_bad_classes.py <out-dir>
"""
import os
import struct
import sys


class Pool:
    def __init__(self):
        self.entries = []
        self.index = {}

    def _add(self, key, data, slots=1):
        if key in self.index:
            return self.index[key]
        idx = 1 + sum(e[1] for e in self.entries)
        self.entries.append((data, slots))
        self.index[key] = idx
        return idx

    def utf8(self, s):
        b = s.encode("utf-8")
        return self._add(("u", s), b"\x01" + struct.pack(">H", len(b)) + b)

    def cls(self, name):
        n = self.utf8(name)
        return self._add(("c", name), b"\x07" + struct.pack(">H", n))

    def string(self, s):
        n = self.utf8(s)
        return self._add(("s", s), b"\x08" + struct.pack(">H", n))

    def nat(self, name, desc):
        a, b = self.utf8(name), self.utf8(desc)
        return self._add(("nt", name, desc), b"\x0c" + struct.pack(">HH", a, b))

    def field(self, owner, name, desc):
        c, nt = self.cls(owner), self.nat(name, desc)
        return self._add(("f", owner, name, desc), b"\x09" + struct.pack(">HH", c, nt))

    def method(self, owner, name, desc):
        c, nt = self.cls(owner), self.nat(name, desc)
        return self._add(("m", owner, name, desc), b"\x0a" + struct.pack(">HH", c, nt))

    def bytes(self):
        count = 1 + sum(e[1] for e in self.entries)
        return struct.pack(">H", count) + b"".join(e[0] for e in self.entries)


def attribute(pool, name, payload):
    return struct.pack(">HI", pool.utf8(name), len(payload)) + payload


def code_attr(pool, code, max_stack=2, max_locals=1, handlers=(), attrs=()):
    body = struct.pack(">HHI", max_stack, max_locals, len(code)) + code
    body += struct.pack(">H", len(handlers))
    for (s, e, h, t) in handlers:
        body += struct.pack(">HHHH", s, e, h, t)
    body += struct.pack(">H", len(attrs)) + b"".join(attrs)
    return attribute(pool, "Code", body)


def class_file(name, build_code, major=65, extra_class_attrs=None):
    pool = Pool()
    this = pool.cls(name)
    sup = pool.cls("java/lang/Object")
    code = build_code(pool)
    methods = [(0x0009, "main", "([Ljava/lang/String;)V", code)]
    out = b"\xca\xfe\xba\xbe" + struct.pack(">HH", 0, major)
    mbytes = b""
    for flags, mname, desc, attr in methods:
        mbytes += struct.pack(">HHHH", flags, pool.utf8(mname), pool.utf8(desc), 1) + attr
    cattrs = extra_class_attrs(pool) if extra_class_attrs else []
    out += pool.bytes()
    out += struct.pack(">HHH", 0x0021, this, sup)
    out += struct.pack(">H", 0)  # interfaces
    out += struct.pack(">H", 0)  # fields
    out += struct.pack(">H", len(methods)) + mbytes
    out += struct.pack(">H", len(cattrs)) + b"".join(cattrs)
    return out


def println(pool, text):
    out = pool.field("java/lang/System", "out", "Ljava/io/PrintStream;")
    pr = pool.method("java/io/PrintStream", "println", "(Ljava/lang/String;)V")
    s = pool.string(text)
    return b"\xb2" + struct.pack(">H", out) + b"\x13" + struct.pack(">H", s) + b"\xb6" + struct.pack(">H", pr)


CASES = {}


def case(name):
    def register(fn):
        CASES[name] = fn
        return fn
    return register


@case("Control")
def _(pool):  # well-formed: prints and returns
    return code_attr(pool, println(pool, "control ok") + b"\xb1")


@case("StackUnderflow")
def _(pool):  # pop on an empty stack
    return code_attr(pool, b"\x57\xb1")


@case("StackOverflowMax")
def _(pool):  # pushes 3 values with max_stack=1
    return code_attr(pool, b"\x03\x04\x05\x57\x57\x57\xb1", max_stack=1)


@case("WildBranch")
def _(pool):  # goto +100, outside the code
    return code_attr(pool, b"\xa7\x00\x64\xb1")


@case("MidInstruction")
def _(pool):  # goto into the operand of sipush
    return code_attr(pool, b"\xa7\x00\x04\x11\x00\xb1\x57\xb1")


@case("BadHandler")
def _(pool):  # handler pc past the end of the code
    return code_attr(pool, b"\x00\xb1", handlers=[(0, 1, 50, 0)])


@case("BadCPIndex")
def _(pool):  # ldc of a constant-pool index that does not exist
    return code_attr(pool, b"\x13\x03\xe7\x57\xb1")


@case("BadLocal")
def _(pool):  # iload 50 with max_locals 1
    return code_attr(pool, b"\x15\x32\x57\xb1", max_locals=1)


@case("TypeConfusion")
def _(pool):  # arraylength of an int
    return code_attr(pool, b"\x03\xbe\x57\xb1")


@case("FallOffEnd")
def _(pool):  # no return at the end
    return code_attr(pool, b"\x00")


@case("TruncatedInsn")
def _(pool):  # sipush missing its operand bytes
    return code_attr(pool, b"\x11")


@case("UnknownOpcode")
def _(pool):  # 0xcb is not assigned
    return code_attr(pool, b"\xcb\xb1")


@case("HugeAttrLength")
def _(pool):  # a Code attribute that claims 0xFFFFFFF0 bytes
    return struct.pack(">HI", pool.utf8("Code"), 0xFFFFFFF0) + b"\x00\x01"


@case("ReceiverConfusion")
def _(pool):  # String.length() called on an Integer (the JVM: VerifyError)
    value_of = pool.method("java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;")
    length = pool.method("java/lang/String", "length", "()I")
    out = pool.field("java/lang/System", "out", "Ljava/io/PrintStream;")
    pr = pool.method("java/io/PrintStream", "println", "(I)V")
    code = (b"\x08" + b"\xb8" + struct.pack(">H", value_of)      # iconst_5; invokestatic Integer.valueOf
            + b"\xb6" + struct.pack(">H", length) + b"\x3c"      # invokevirtual String.length; istore_1
            + b"\xb2" + struct.pack(">H", out) + b"\x1b"         # getstatic out; iload_1
            + b"\xb6" + struct.pack(">H", pr) + b"\xb1")         # invokevirtual println(I); return
    return code_attr(pool, code, max_stack=2, max_locals=2)


@case("ArgumentConfusion")
def _(pool):  # an Integer passed where a String parameter is declared
    value_of = pool.method("java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;")
    out = pool.field("java/lang/System", "out", "Ljava/io/PrintStream;")
    pr = pool.method("java/io/PrintStream", "println", "(Ljava/lang/String;)V")
    code = (b"\xb2" + struct.pack(">H", out) + b"\x08"          # getstatic out; iconst_5
            + b"\xb8" + struct.pack(">H", value_of)               # Integer.valueOf
            + b"\xb6" + struct.pack(">H", pr) + b"\xb1")          # println(String) with an Integer
    return code_attr(pool, code, max_stack=2, max_locals=1)


@case("LineTableTruncated")
def _(pool):  # LineNumberTable claims 5 rows, has 1 (prints, then throws)
    lnt = attribute(pool, "LineNumberTable", struct.pack(">HHH", 5, 0, 42))
    npe = pool.cls("java/lang/IllegalStateException")
    init = pool.method("java/lang/IllegalStateException", "<init>", "()V")
    code = (println(pool, "line table case") + b"\xbb" + struct.pack(">H", npe) + b"\x59"
            + b"\xb7" + struct.pack(">H", init) + b"\xbf")
    return code_attr(pool, code, max_stack=2, attrs=[lnt])


def main():
    out = sys.argv[1]
    for name, build in CASES.items():
        d = os.path.join(out, name)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, name + ".class"), "wb") as f:
            f.write(class_file(name, build))
    # JSR/RET in a Java 5 (major 49) class: jsr to a subroutine that returns.
    d = os.path.join(out, "JsrRet")
    os.makedirs(d, exist_ok=True)
    def jsr(pool):
        # 0: jsr +4 (-> 4); 3: return; 4: astore_0? (local 0 holds args) use astore 1; 6: ret 1
        code = b"\xa8\x00\x04" + b"\xb1" + b"\x4c" + b"\xa9\x01"
        return code_attr(pool, code, max_stack=1, max_locals=2)
    with open(os.path.join(d, "JsrRet.class"), "wb") as f:
        f.write(class_file("JsrRet", jsr, major=49))
    print("wrote", len(CASES) + 1, "classes under", out)


if __name__ == "__main__":
    main()
