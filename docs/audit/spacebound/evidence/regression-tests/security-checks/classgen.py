#!/usr/bin/env python3
"""Write the small class files that javac does not emit.

    classgen.py CASE OUT-DIR [N]

Each case writes OUT-DIR/Main.class (and nothing else) with a public static
void main(String[]). The cases are inputs for the compiler's own checks:

  control           prints "control ok"
  integer-receiver  String.length() on an Integer
  object-receiver   String.length() on a new java.lang.Object
  object-argument   a new java.lang.Object passed as a String argument
  object-field      getfield Main.x on a new java.lang.Object
  object-return     a method typed String returns a new java.lang.Object
  byte-array        iaload on a byte[] (a documented verifier gap)
  uninitialized     a method called on an object before its constructor
  max-locals-0      an instance method that declares max_locals 0
  deep-annotation   a class annotation whose value is N nested arrays
  underflow         pop on an empty stack, with a line number table (line 7)
  short-enclosing   a 2-byte EnclosingMethod on a class listed in InnerClasses
  stack-underflow, wild-branch, bad-handler, bad-constant, bad-local,
  fall-off-end, truncated-instruction, unknown-opcode, huge-attribute,
  short-line-table, short-bootstrap, custom-indy
                    malformed or unsupported code, one case each
"""
import os
import struct
import sys


class Class:
    def __init__(self, name):
        self.name, self.pool, self.index = name, [], {}
        self.fields, self.methods, self.attributes = [], [], []

    def _add(self, key, data):
        if key not in self.index:
            self.pool.append(data)
            self.index[key] = len(self.pool)
        return struct.pack(">H", self.index[key])

    def utf8(self, s):
        b = s.encode()
        return self._add(("u", s), b"\x01" + struct.pack(">H", len(b)) + b)

    def cls(self, name):
        return self._add(("c", name), b"\x07" + self.utf8(name))

    def string(self, s):
        return self._add(("s", s), b"\x08" + self.utf8(s))

    def _nat(self, name, desc):
        return self._add(("nt", name, desc), b"\x0c" + self.utf8(name) + self.utf8(desc))

    def field_ref(self, owner, name, desc):
        return self._add(("f", owner, name, desc), b"\x09" + self.cls(owner) + self._nat(name, desc))

    def method_ref(self, owner, name, desc):
        return self._add(("m", owner, name, desc), b"\x0a" + self.cls(owner) + self._nat(name, desc))

    def attribute(self, name, payload):
        return self.utf8(name) + struct.pack(">I", len(payload)) + payload

    def field(self, flags, name, desc):
        self.fields.append(struct.pack(">H", flags) + self.utf8(name) + self.utf8(desc) + b"\x00\x00")

    def method(self, flags, name, desc, code, max_stack, max_locals, line=None, handler=None, lines=None):
        body = struct.pack(">HHI", max_stack, max_locals, len(code)) + code
        body += b"\x00\x00" if handler is None else b"\x00\x01" + struct.pack(">HHHH", *handler)
        if lines is not None:  # a LineNumberTable given as raw bytes
            body += b"\x00\x01" + self.attribute("LineNumberTable", lines)
        elif line is None:
            body += b"\x00\x00"
        else:  # a LineNumberTable with one row: pc 0 is on this line
            body += b"\x00\x01" + self.attribute("LineNumberTable", struct.pack(">HHH", 1, 0, line))
            self.attributes.append(self.attribute("SourceFile", self.utf8(self.name + ".java")))
        self.methods.append(
            struct.pack(">H", flags) + self.utf8(name) + self.utf8(desc) + b"\x00\x01"
            + self.attribute("Code", body))

    def write(self, directory):
        this, parent = self.cls(self.name), self.cls("java/lang/Object")
        os.makedirs(directory, exist_ok=True)

        def table(items):
            return struct.pack(">H", len(items)) + b"".join(items)

        data = (b"\xca\xfe\xba\xbe" + struct.pack(">HH", 0, 65)
                + struct.pack(">H", len(self.pool) + 1) + b"".join(self.pool)
                + struct.pack(">H", 0x0021) + this + parent + b"\x00\x00"
                + table(self.fields) + table(self.methods) + table(self.attributes))
        with open(os.path.join(directory, self.name + ".class"), "wb") as out:
            out.write(data)


MAIN = (0x0009, "main", "([Ljava/lang/String;)V")
NEW, DUP, RETURN, ARETURN = b"\xbb", b"\x59", b"\xb1", b"\xb0"
GETSTATIC, GETFIELD = b"\xb2", b"\xb4"
INVOKEVIRTUAL, INVOKESPECIAL, INVOKESTATIC = b"\xb6", b"\xb7", b"\xb8"


def new(c, name):
    """new name; dup; invokespecial name.<init>()V"""
    return NEW + c.cls(name) + DUP + INVOKESPECIAL + c.method_ref(name, "<init>", "()V")


def out(c):
    return GETSTATIC + c.field_ref("java/lang/System", "out", "Ljava/io/PrintStream;")


def println(c, desc):
    return INVOKEVIRTUAL + c.method_ref("java/io/PrintStream", "println", "(%s)V" % desc)


def constructor(c):
    code = b"\x2a" + INVOKESPECIAL + c.method_ref("java/lang/Object", "<init>", "()V") + RETURN
    c.method(0x0001, "<init>", "()V", code, 1, 1)


MALFORMED = {
    "stack-underflow": b"\x57\xb1",
    "wild-branch": b"\xa7\x00\x64\xb1",
    "bad-handler": b"\x00\xb1",
    "bad-constant": b"\x13\x03\xe7\x57\xb1",
    "bad-local": b"\x15\x32\x57\xb1",
    "fall-off-end": b"\x00",
    "truncated-instruction": b"\x11",
    "unknown-opcode": b"\xcb\xb1",
    "huge-attribute": b"",
}


def build(case, depth):
    c = Class("Main")
    length = lambda: INVOKEVIRTUAL + c.method_ref("java/lang/String", "length", "()I")
    if case == "control":
        code = out(c) + b"\x13" + c.string("control ok") + println(c, "Ljava/lang/String;") + RETURN
    elif case == "integer-receiver":
        value_of = c.method_ref("java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;")
        code = out(c) + b"\x08" + INVOKESTATIC + value_of + length() + println(c, "I") + RETURN
    elif case == "object-receiver":
        code = out(c) + new(c, "java/lang/Object") + length() + println(c, "I") + RETURN
    elif case == "object-argument":
        code = out(c) + new(c, "java/lang/Object") + println(c, "Ljava/lang/String;") + RETURN
    elif case == "object-field":
        c.field(0x0001, "x", "I")
        code = (out(c) + new(c, "java/lang/Object") + GETFIELD + c.field_ref("Main", "x", "I")
                + println(c, "I") + RETURN)
    elif case == "object-return":
        c.method(0x0009, "text", "()Ljava/lang/String;", new(c, "java/lang/Object") + ARETURN, 2, 0)
        code = (out(c) + INVOKESTATIC + c.method_ref("Main", "text", "()Ljava/lang/String;")
                + length() + println(c, "I") + RETURN)
    elif case == "byte-array":
        code = out(c) + b"\x07\xbc\x08\x03\x2e" + println(c, "I") + RETURN  # iconst_4 newarray byte iconst_0 iaload
    elif case == "uninitialized":
        constructor(c)
        c.method(0x0001, "bare", "()V", RETURN, 0, 1)
        code = NEW + c.cls("Main") + INVOKEVIRTUAL + c.method_ref("Main", "bare", "()V") + RETURN
    elif case == "max-locals-0":
        constructor(c)
        c.method(0x0001, "bare", "()V", RETURN, 0, 0)
        code = new(c, "Main") + INVOKEVIRTUAL + c.method_ref("Main", "bare", "()V") + RETURN
    elif case == "deep-annotation":
        constructor(c)
        # element_value: '[' num_values=1, repeated, then an empty array.
        value = b"[\x00\x01" * (depth - 1) + b"[\x00\x00"
        annotation = c.utf8("LMark;") + b"\x00\x01" + c.utf8("value") + value
        c.attributes.append(c.attribute("RuntimeVisibleAnnotations", b"\x00\x01" + annotation))
        code = (new(c, "Main") + b"\x57" + out(c) + b"\x13" + c.string("annotated")
                + println(c, "Ljava/lang/String;") + RETURN)
    elif case == "short-enclosing":
        entry = c.cls("Main") + b"\x00\x00\x00\x00\x00\x00"
        c.attributes.append(c.attribute("InnerClasses", b"\x00\x01" + entry))
        c.attributes.append(c.attribute("EnclosingMethod", c.cls("Main")))
        code = out(c) + b"\x13" + c.string("ok") + println(c, "Ljava/lang/String;") + RETURN
    elif case == "underflow":
        code = b"\x57" + RETURN
    elif case in MALFORMED:
        code, stack = MALFORMED[case], 1
        if case == "bad-handler":
            c.method(*MAIN, code, stack, 1, handler=(0, 1, 50, 0))
            return c
        if case == "huge-attribute":
            c.methods.append(struct.pack(">H", 9) + c.utf8("main") + c.utf8("([Ljava/lang/String;)V")
                             + b"\x00\x01" + c.utf8("Code") + struct.pack(">I", 0xFFFFFFF0) + b"\x00\x01")
            return c
        c.method(*MAIN, code, stack, 1)
        return c
    elif case == "short-line-table":
        code = out(c) + b"\x13" + c.string("ran") + println(c, "Ljava/lang/String;") + RETURN
        c.method(*MAIN, code, 2, 1, lines=struct.pack(">HHH", 5, 0, 42))
        return c
    elif case == "short-bootstrap":
        c.attributes.append(c.attribute("BootstrapMethods", b"\x00\x01"))  # one entry, none given
        code = out(c) + b"\x13" + c.string("ran") + println(c, "Ljava/lang/String;") + RETURN
    elif case == "custom-indy":
        lookup = "Ljava/lang/invoke/MethodHandles$Lookup;Ljava/lang/String;Ljava/lang/invoke/MethodType;"
        bootstrap = "(%s)Ljava/lang/invoke/CallSite;" % lookup
        c.method(0x0009, "bootstrap", bootstrap, b"\x01" + ARETURN, 1, 3)
        handle = c._add(("h",), b"\x0f\x06" + c.method_ref("Main", "bootstrap", bootstrap))
        c.attributes.append(c.attribute("BootstrapMethods", b"\x00\x01" + handle + b"\x00\x00"))
        site = c._add(("indy",), b"\x12\x00\x00" + c._nat("go", "()V"))
        code = b"\xba" + site + b"\x00\x00" + RETURN
    else:
        sys.exit("unknown case " + case)
    c.method(*MAIN, code, 4, 1, line=7 if case == "underflow" else None)
    return c


if __name__ == "__main__":
    case, directory = sys.argv[1], sys.argv[2]
    build(case, int(sys.argv[3]) if len(sys.argv) > 3 else 1).write(directory)
