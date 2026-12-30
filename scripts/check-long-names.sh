#!/usr/bin/env bash
# Class names up to the JVM's 65,535-byte limit: codegen symbols, class
# loading, Class.forName/getName and static calls match the JVM byte for byte.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }
[ -f "$JAVA_HOME/jmods/java.base.jmod" ] || {
  echo "JDK has no jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }

sb_build
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

python3 - "$OUT" <<'PY'
import os, struct, sys, zipfile

out = sys.argv[1]

def utf8(pool, s):
    b = s.encode('utf-8')
    pool.append((1, struct.pack('>H', len(b)) + b))
    return len(pool)

def klass(pool, name):
    ni = utf8(pool, name)
    pool.append((7, struct.pack('>H', ni)))
    return len(pool)

def nat(pool, name, desc):
    ni = utf8(pool, name)
    di = utf8(pool, desc)
    pool.append((12, struct.pack('>HH', ni, di)))
    return len(pool)

def member(pool, tag, owner, name, desc):
    ci = klass(pool, owner)
    nti = nat(pool, name, desc)
    pool.append((tag, struct.pack('>HH', ci, nti)))
    return len(pool)

def class_bytes(pool, access, this, sup, methods):
    outb = b'\xca\xfe\xba\xbe' + struct.pack('>HH', 0, 65) + struct.pack('>H', len(pool) + 1)
    for tag, payload in pool:
        outb += bytes([tag]) + payload
    outb += struct.pack('>HHHH', access, this, sup, 0)
    outb += struct.pack('>H', 0)
    outb += struct.pack('>H', len(methods)) + b''.join(methods)
    outb += struct.pack('>H', 0)
    return outb

def long_class(name):
    pool = []
    this = klass(pool, name)
    sup = klass(pool, 'java/lang/Object')
    code_name = utf8(pool, 'Code')
    run_name = utf8(pool, 'run')
    run_desc = utf8(pool, '()I')
    init_name = utf8(pool, '<init>')
    init_desc = utf8(pool, '()V')
    mr = member(pool, 10, 'java/lang/Object', '<init>', '()V')
    methods = []
    init_code = bytes([0x2a, 0xb7, mr >> 8, mr & 0xff, 0xb1])
    run_code = bytes([0x10, 42, 0xac])
    for access, ni, di, code, stack in [
        (0x0001, init_name, init_desc, init_code, 1),
        (0x0009, run_name, run_desc, run_code, 1),
    ]:
        attr = struct.pack('>HHI', stack, 1, len(code)) + code + struct.pack('>HH', 0, 0)
        methods.append(struct.pack('>HHHH', access, ni, di, 1)
                       + struct.pack('>HI', code_name, len(attr)) + attr)
    return class_bytes(pool, 0x0021, this, sup, methods)

def main_class(name):
    pool = []
    this = klass(pool, 'Main')
    sup = klass(pool, 'java/lang/Object')
    code_name = utf8(pool, 'Code')
    main_name = utf8(pool, 'main')
    main_desc = utf8(pool, '([Ljava/lang/String;)V')
    sysout = member(pool, 9, 'java/lang/System', 'out', 'Ljava/io/PrintStream;')
    println = member(pool, 10, 'java/io/PrintStream', 'println', '(Ljava/lang/String;)V')
    forname = member(pool, 10, 'java/lang/Class', 'forName', '(Ljava/lang/String;)Ljava/lang/Class;')
    getname = member(pool, 10, 'java/lang/Class', 'getName', '()Ljava/lang/String;')
    si = utf8(pool, name)
    pool.append((8, struct.pack('>H', si)))
    strconst = len(pool)
    longrun = member(pool, 10, name, 'run', '()I')
    printint = member(pool, 10, 'java/io/PrintStream', 'println', '(I)V')
    code = bytearray()
    def u2(v): code.extend(struct.pack('>H', v))
    def ldc(i):
        if i <= 255:
            code.extend([0x12, i])
        else:
            code.extend([0x13, i >> 8, i & 0xff])
    code.append(0xb2); u2(sysout)
    ldc(strconst); code.append(0xb8); u2(forname)
    code.append(0xb6); u2(getname)
    code.append(0xb6); u2(println)
    code.append(0xb2); u2(sysout)
    code.append(0xb8); u2(longrun)
    code.append(0xb6); u2(printint)
    code.append(0xb1)
    method = struct.pack('>HHHH', 0x0009, main_name, main_desc, 1)
    attr = struct.pack('>HHI', 4, 2, len(code)) + bytes(code) + struct.pack('>HH', 0, 0)
    method += struct.pack('>HI', code_name, len(attr)) + attr
    return class_bytes(pool, 0x0021, this, sup, [method])

for length in (1000, 65520):
    name = 'a' * length
    jar = os.path.join(out, 'long-%d.jar' % length)
    with zipfile.ZipFile(jar, 'w', zipfile.ZIP_DEFLATED) as z:
        z.writestr(name + '.class', long_class(name))
        z.writestr('Main.class', main_class(name))
PY

fail=0
for length in 1000 65520; do
  jar="$OUT/long-$length.jar"
  base="$OUT/long-$length"
  java -cp "$jar" Main >"$base.jvm.out" 2>"$base.jvm.err"
  if ! "$SPACEBOUND" build -o "$base" --main-class Main --jdk "$JAVA_HOME" "$jar" \
      >"$base.build.log" 2>&1; then
    echo "FAIL long-$length: build failed"; tail -10 "$base.build.log"; fail=1; continue
  fi
  "$base" >"$base.sb.out" 2>"$base.sb.err"
  if ! cmp -s "$base.jvm.out" "$base.sb.out"; then
    echo "FAIL long-$length: stdout differs"; fail=1
  elif [ -s "$base.sb.err" ]; then
    echo "FAIL long-$length: unexpected stderr"; cat "$base.sb.err"; fail=1
  else
    echo "ok long-$length"
  fi
done
# Reflection and annotations with 600-character names of members and types.
if python3 fixtures/long-names/run.py --sb "$SPACEBOUND" --java-home "$JAVA_HOME" --work "$OUT/members"; then
  echo "ok long-members"
else
  echo "FAIL long-members"; fail=1
fi
[ "$fail" = 0 ] && echo "LONG NAMES PASSED" || { echo "LONG NAMES FAILED"; exit 1; }
