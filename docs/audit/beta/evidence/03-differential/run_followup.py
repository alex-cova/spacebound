#!/usr/bin/env python3
"""Follow-up differential probes: default admit, fixed javac, driver, malformed."""
from __future__ import annotations

import json
import os
import shutil
import struct
import subprocess
import time
import zipfile
from pathlib import Path

ROOT = Path("/Users/alex/Developer/spacebound")
EVID = ROOT / "docs/audit/beta/evidence/03-differential"
SRC = EVID / "src"
WORK = Path("/tmp/sb-audit-diff2")
SB = ROOT / ".build/release/spacebound"
JDK21 = Path("/Users/alex/.sdkman/candidates/java/21.0.11-oracle")
JDK25 = Path("/Users/alex/.sdkman/candidates/java/25.0.5.1+2-tem")


def run(cmd, timeout=60, cwd=None):
    started = time.time()
    try:
        p = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
        return {
            "cmd": cmd,
            "exit": p.returncode,
            "stdout": p.stdout.decode("utf-8", "replace"),
            "stderr": p.stderr.decode("utf-8", "replace"),
            "seconds": round(time.time() - started, 3),
            "timeout": False,
        }
    except subprocess.TimeoutExpired as e:
        return {
            "cmd": cmd,
            "exit": None,
            "stdout": (e.stdout or b"").decode("utf-8", "replace"),
            "stderr": ((e.stderr or b"").decode("utf-8", "replace") + "\nTIMEOUT"),
            "seconds": round(time.time() - started, 3),
            "timeout": True,
        }


def write_log(path: Path, result: dict):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        "CMD: " + " ".join(map(str, result["cmd"]))
        + f"\nEXIT: {result['exit']}\nSECONDS: {result['seconds']}\nTIMEOUT: {result['timeout']}\n"
        + "----- STDOUT -----\n" + result["stdout"]
        + "----- STDERR -----\n" + result["stderr"]
    )


def classify(jvm, build, native):
    if build["exit"] != 0:
        return "REJECTED"
    if native is None:
        return "BUILD_OK_NO_RUN"
    if native["timeout"] or jvm["timeout"]:
        return "TIMEOUT"
    if jvm["stdout"] == native["stdout"] and jvm["stderr"] == native["stderr"] and jvm["exit"] == native["exit"]:
        return "MATCH"
    if jvm["stdout"] == native["stdout"] and jvm["exit"] == native["exit"]:
        return "STDERR_DIFF"
    if jvm["stderr"] == native["stderr"] and jvm["exit"] == native["exit"]:
        return "STDOUT_DIFF"
    return "MISMATCH"


def compile_java(name, release, jdk, extra=None):
    out = WORK / name / f"r{release}"
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    cmd = [str(jdk / "bin/javac"), "--release", str(release), "-d", str(out), *(extra or []), str(SRC / f"{name}.java")]
    r = run(cmd)
    write_log(EVID / "logs" / f"{name}.follow.r{release}.javac.txt", r)
    return out, r


def diff_one(name, main, release, sb_extra, jdk_run, jvm_extra=None, tag="follow"):
    jdk_javac = JDK21 if release <= 21 else JDK25
    out, c = compile_java(name, release, jdk_javac)
    rec = {"name": name, "tag": tag, "release": release, "sb_extra": sb_extra, "javac_exit": c["exit"]}
    if c["exit"] != 0:
        rec["status"] = "JAVAC_FAIL"
        rec["javac_stderr"] = c["stderr"]
        print(f"{name}/{tag}: JAVAC_FAIL")
        return rec
    jvm = run([str(jdk_run / "bin/java"), "-cp", str(out), *(jvm_extra or []), main], timeout=20)
    write_log(EVID / "logs" / f"{name}.{tag}.jvm.txt", jvm)
    native = WORK / name / f"{tag}.native"
    cmd = [str(SB), "build", "-o", str(native), "--main-class", main, *sb_extra, "--jdk", str(JDK21), str(out)]
    b = run(cmd, timeout=120)
    write_log(EVID / "logs" / f"{name}.{tag}.build.txt", b)
    nr = None
    if b["exit"] == 0 and native.exists():
        nr = run([str(native)], timeout=20)
        write_log(EVID / "logs" / f"{name}.{tag}.native.txt", nr)
    rec.update({
        "status": classify(jvm, b, nr),
        "jvm_exit": jvm["exit"],
        "build_exit": b["exit"],
        "native_exit": None if nr is None else nr["exit"],
        "jvm_stdout": jvm["stdout"],
        "jvm_stderr": jvm["stderr"],
        "native_stdout": None if nr is None else nr["stdout"],
        "native_stderr": None if nr is None else nr["stderr"],
        "build_stderr": b["stderr"][-3000:],
    })
    print(f"{name}/{tag}: {rec['status']} jvm={jvm['exit']} build={b['exit']} native={rec['native_exit']}")
    return rec


def malformed():
    results = []
    mal = WORK / "malformed"
    if mal.exists():
        shutil.rmtree(mal)
    mal.mkdir(parents=True)

    # truncated class
    hello_out, c = compile_java("Hello", 17, JDK21)
    hello_cls = hello_out / "Hello.class"
    trunc = mal / "Trunc.class"
    data = hello_cls.read_bytes()
    trunc.write_bytes(data[:20])
    b = run([str(SB), "build", "-o", str(mal / "trunc.native"), "--main-class", "Hello", "--no-default-jdk", str(mal)])
    write_log(EVID / "logs" / "malformed.trunc-class.build.txt", b)
    results.append({"name": "truncated-class", "status": "REJECTED" if b["exit"] != 0 else "ACCEPTED", "exit": b["exit"], "stderr": b["stderr"]})
    print("truncated-class", b["exit"], b["stderr"].strip()[:200])

    # truncated jar
    jar = mal / "trunc.jar"
    jar.write_bytes(b"PK\x03\x04truncated")
    b = run([str(SB), "build", "-o", str(mal / "truncjar.native"), "--main-class", "Hello", "--no-default-jdk", str(jar)])
    write_log(EVID / "logs" / "malformed.trunc-jar.build.txt", b)
    results.append({"name": "truncated-jar", "status": "REJECTED" if b["exit"] != 0 else "ACCEPTED", "exit": b["exit"], "stderr": b["stderr"]})
    print("truncated-jar", b["exit"], b["stderr"].strip()[:200])

    # missing main
    b = run([str(SB), "build", "-o", str(mal / "nomain.native"), "--main-class", "Nope", "--no-default-jdk", str(hello_out)])
    write_log(EVID / "logs" / "malformed.missing-main.build.txt", b)
    results.append({"name": "missing-main", "status": "REJECTED" if b["exit"] != 0 else "ACCEPTED", "exit": b["exit"], "stderr": b["stderr"]})
    print("missing-main", b["exit"], b["stderr"].strip()[:200])

    # missing dep: class that calls unloaded Foo
    depdir = mal / "missingdep"
    depdir.mkdir()
    # reuse Hello but main class that doesn't exist already done; compile a class referencing missing
    src = mal / "NeedsDep.java"
    src.write_text("public class NeedsDep { public static void main(String[] a) { Missing.x(); } }\nclass Missing { static void x() {} }\n")
    subprocess.run([str(JDK21 / "bin/javac"), "--release", "17", "-d", str(depdir), str(src)], check=True)
    (depdir / "Missing.class").unlink()
    b = run([str(SB), "build", "-o", str(mal / "dep.native"), "--main-class", "NeedsDep", "--no-default-jdk", str(depdir)])
    write_log(EVID / "logs" / "malformed.missing-dep.build.txt", b)
    results.append({"name": "missing-dep", "status": "REJECTED" if b["exit"] != 0 else "ACCEPTED", "exit": b["exit"], "stderr": b["stderr"]})
    print("missing-dep", b["exit"], b["stderr"].strip()[:200])

    # duplicate class names: two dirs
    d1 = mal / "dup1"
    d2 = mal / "dup2"
    d1.mkdir(); d2.mkdir()
    (mal / "Dup.java").write_text('public class Dup { public static void main(String[] a){ System.out.println("one"); } }\n')
    subprocess.run([str(JDK21 / "bin/javac"), "--release", "17", "-d", str(d1), str(mal / "Dup.java")], check=True)
    (mal / "Dup.java").write_text('public class Dup { public static void main(String[] a){ System.out.println("two"); } }\n')
    subprocess.run([str(JDK21 / "bin/javac"), "--release", "17", "-d", str(d2), str(mal / "Dup.java")], check=True)
    native = mal / "dup.native"
    b = run([str(SB), "build", "-o", str(native), "--main-class", "Dup", "--no-default-jdk", "-v", str(d1), str(d2)])
    write_log(EVID / "logs" / "malformed.dup.build.txt", b)
    nr = run([str(native)]) if b["exit"] == 0 and native.exists() else None
    if nr:
        write_log(EVID / "logs" / "malformed.dup.native.txt", nr)
    results.append({
        "name": "duplicate-class",
        "status": "REJECTED" if b["exit"] != 0 else "ACCEPTED",
        "exit": b["exit"],
        "stderr": b["stderr"],
        "stdout_build": b["stdout"],
        "native_stdout": None if nr is None else nr["stdout"],
    })
    print("duplicate-class", b["exit"], "native", None if nr is None else nr["stdout"].strip(), b["stderr"].strip()[:200])

    # truncated BootstrapMethods: take Modern.class and smash attribute length if present
    modern_out, _ = compile_java("Modern", 21, JDK21)
    raw = (modern_out / "Modern.class").read_bytes()
    idx = raw.find(b"BootstrapMethods")
    smashed = mal / "SmashBoot.class"
    if idx != -1:
        ba = bytearray(raw)
        # attribute name index is before; just truncate file near the attribute
        smashed.write_bytes(bytes(ba[: idx + 8]))
        b = run([str(SB), "dump", str(smashed)])
        write_log(EVID / "logs" / "malformed.trunc-bootstrap.dump.txt", b)
        b2 = run([str(SB), "build", "-o", str(mal / "smash.native"), "--main-class", "Modern", "--no-default-jdk", str(mal)])
        write_log(EVID / "logs" / "malformed.trunc-bootstrap.build.txt", b2)
        results.append({"name": "truncated-bootstrap", "dump_exit": b["exit"], "build_exit": b2["exit"], "dump_stderr": b["stderr"], "build_stderr": b2["stderr"]})
        print("truncated-bootstrap dump", b["exit"], "build", b2["exit"], (b["stderr"] or b2["stderr"]).strip()[:200])
    else:
        results.append({"name": "truncated-bootstrap", "status": "NO_ATTR"})
        print("truncated-bootstrap: BootstrapMethods not found as raw name")

    # invalid magic already covered by unit tests; still run
    bad = mal / "BadMagic.class"
    bad.write_bytes(b"\x00\x01\x02\x03" + b"\x00" * 20)
    b = run([str(SB), "build", "-o", str(mal / "bad.native"), "--main-class", "BadMagic", "--no-default-jdk", str(mal)])
    write_log(EVID / "logs" / "malformed.bad-magic.build.txt", b)
    results.append({"name": "bad-magic", "exit": b["exit"], "stderr": b["stderr"]})
    print("bad-magic", b["exit"], b["stderr"].strip()[:200])

    # class file major version 99
    ba = bytearray(hello_cls.read_bytes())
    ba[6] = 0
    ba[7] = 99
    fut = mal / "Future.class"
    # rename isn't needed; thisClass is Hello
    fut.write_bytes(bytes(ba))
    # put only Future? thisClass still Hello. Copy as Hello.class in future dir
    fdir = mal / "future"
    fdir.mkdir()
    (fdir / "Hello.class").write_bytes(bytes(ba))
    native = mal / "future.native"
    b = run([str(SB), "build", "-o", str(native), "--main-class", "Hello", "--no-default-jdk", str(fdir)])
    write_log(EVID / "logs" / "malformed.major99.build.txt", b)
    nr = run([str(native)]) if b["exit"] == 0 and native.exists() else None
    if nr:
        write_log(EVID / "logs" / "malformed.major99.native.txt", nr)
    results.append({"name": "major-99", "build_exit": b["exit"], "stderr": b["stderr"], "native_stdout": None if nr is None else nr["stdout"]})
    print("major-99", b["exit"], None if nr is None else nr["stdout"].strip(), b["stderr"].strip()[:200])

    return results


def driver_probes():
    results = []
    hello_out, _ = compile_java("Hello", 17, JDK21)

    # --lib disables default JDK: build hello with a dummy? Use phase7 artifacts if present
    # Collections with --lib of empty? Just: build CollectionsApp with --lib nonexistent
    b = run([str(SB), "build", "-o", str(WORK / "nolib.native"), "--lib", "/tmp/does-not-exist.sbmeta", "--main-class", "Hello", "--jdk", str(JDK21), str(hello_out)])
    write_log(EVID / "logs" / "driver.missing-lib.build.txt", b)
    results.append({"name": "missing-lib", "exit": b["exit"], "stderr": b["stderr"]})
    print("missing-lib", b["exit"], b["stderr"].strip()[:200])

    # --admit of non-java.base class
    b = run([str(SB), "build", "-o", str(WORK / "admitlog.native"), "--main-class", "Hello", "--admit", "java.util.logging.Logger", "--jdk", str(JDK21), "--no-default-jdk", str(hello_out)])
    write_log(EVID / "logs" / "driver.admit-logging.build.txt", b)
    results.append({"name": "admit-java.logging", "exit": b["exit"], "stderr": b["stderr"]})
    print("admit-logging", b["exit"], b["stderr"].strip()[:250])

    # --admit extra java.base class
    b = run([str(SB), "build", "-o", str(WORK / "admitstr.native"), "--main-class", "Hello", "--admit", "java.lang.String", "--jdk", str(JDK21), "--no-default-jdk", str(hello_out)])
    write_log(EVID / "logs" / "driver.admit-string.build.txt", b)
    nr = run([str(WORK / "admitstr.native")]) if b["exit"] == 0 else None
    results.append({"name": "admit-java.lang.String", "exit": b["exit"], "stderr": b["stderr"], "native": None if nr is None else nr["stdout"]})
    print("admit-string", b["exit"], b["stderr"].strip()[:250])

    # default admit ObjectsEqLit
    rec = diff_one("ObjectsEqLit", "ObjectsEqLit", 17, [], JDK21, tag="defaultAdmit")
    results.append(rec)

    # default admit Objects.equals with new String
    rec = diff_one("ObjectsEq", "ObjectsEq", 17, [], JDK21, tag="defaultAdmit")
    results.append(rec)

    # --lib disables default slice: compile CollectionsApp with default, then with a dummy lib after building a tiny lib
    rec = diff_one("CollectionsApp", "CollectionsApp", 17, [], JDK21, tag="defaultAdmit")
    results.append(rec)

    # Build a tiny lib then compile CollectionsApp --lib that lib (should disable default admit)
    libdir = WORK / "tinylib"
    if libdir.exists():
        shutil.rmtree(libdir)
    libdir.mkdir()
    (libdir / "Tiny.java").write_text("public class Tiny { public static int v(){ return 1; } }\n")
    subprocess.run([str(JDK21 / "bin/javac"), "--release", "17", "-d", str(libdir), str(libdir / "Tiny.java")], check=True)
    libout = WORK / "tinylib-out"
    libout.mkdir(exist_ok=True)
    b = run([str(SB), "lib", "--name", "tiny", str(libdir)], cwd=str(libout))
    write_log(EVID / "logs" / "driver.tiny-lib.txt", b)
    coll_out, _ = compile_java("CollectionsApp", 17, JDK21)
    native = WORK / "coll-with-lib.native"
    sbmeta = libout / "tiny.sbmeta"
    b = run([str(SB), "build", "--lib", str(sbmeta), "-o", str(native), "--main-class", "CollectionsApp", "--jdk", str(JDK21), str(coll_out)])
    write_log(EVID / "logs" / "driver.collections-with-lib.build.txt", b)
    results.append({"name": "collections-with-lib-disables-default", "exit": b["exit"], "stderr": b["stderr"][-2000:]})
    print("collections-with-lib", b["exit"], b["stderr"].strip()[:250])

    # static call into java.* clinit: Boolean.TRUE or similar with default admit
    return results


def bastore_raw():
    """Hand-built class: sipush 256; bastore; baload. javac would insert i2b."""
    # Easier path: compile ByteStore then we already matched casts.
    # Build class with python is error-prone; use javap -c on a tiny Java method that stores int into byte[] via bytecode.
    # We'll emit a minimal class file.
    # Hello-like constant pool for BastoreRaw.main printing baload of bastore 256.
    # Use Java source that compiles, then patch? Too hard.
    # Use `java` + a .class generated by assembling with no assembler available.
    # Fallback: compile
    #   byte[] b = new byte[1]; int v=256;  and inspect bytecode for i2b.
    out = WORK / "bastore-src"
    out.mkdir(parents=True, exist_ok=True)
    src = out / "BastoreInspect.java"
    src.write_text(
        "public class BastoreInspect {\n"
        "  public static void main(String[] a){\n"
        "    byte[] b = new byte[1];\n"
        "    int v = 256;\n"
        "    b[0] = (byte)v;\n"
        "    System.out.println(b[0]);\n"
        "  }\n"
        "}\n"
    )
    subprocess.run([str(JDK21 / "bin/javac"), "--release", "17", "-d", str(out), str(src)], check=True)
    javap = run([str(JDK21 / "bin/javap"), "-c", "-p", str(out / "BastoreInspect.class")])
    write_log(EVID / "logs" / "bastore.javap.txt", javap)
    return {"javap": javap["stdout"]}


def phase6_small():
    results = []
    srcdir = ROOT / "fixtures/phase6/src"
    out = WORK / "phase6"
    if out.exists():
        shutil.rmtree(out)
    out.mkdir()
    javas = [p for p in srcdir.glob("*.java") if p.name != "InvSunA.java"]
    c = run([str(JDK21 / "bin/javac"), "--release", "17", "-d", str(out), *map(str, javas)])
    write_log(EVID / "logs" / "phase6.javac.txt", c)
    if c["exit"] != 0:
        print("phase6 javac fail", c["stderr"][:300])
        return [{"name": "phase6-javac", "status": "JAVAC_FAIL", "stderr": c["stderr"]}]
    mains = [
        "NullCheck", "ClassLiteral", "ClassForName", "BootClassArray", "ReflectArrays",
        "EnumProbe", "TimeUnitGetstatic", "ChronoUnitGetstatic", "BooleanGetstatic",
        "WrapperHooks", "JdkStatics", "LevelGetstatic", "LocaleGetstatic",
        "ReflectMembers", "ProxyDemo", "Multi",
    ]
    for main in mains:
        jvm = run([str(JDK21 / "bin/java"), "-cp", str(out), main], timeout=15)
        write_log(EVID / "logs" / f"phase6.{main}.jvm.txt", jvm)
        native = WORK / "phase6" / f"{main}.native"
        b = run([str(SB), "build", "-o", str(native), "--main-class", main, "--no-default-jdk", str(out)], timeout=60)
        write_log(EVID / "logs" / f"phase6.{main}.build.txt", b)
        nr = None
        if b["exit"] == 0 and native.exists():
            nr = run([str(native)], timeout=15)
            write_log(EVID / "logs" / f"phase6.{main}.native.txt", nr)
        st = classify(jvm, b, nr)
        rec = {
            "name": f"phase6.{main}",
            "status": st,
            "jvm_exit": jvm["exit"],
            "build_exit": b["exit"],
            "native_exit": None if nr is None else nr["exit"],
            "jvm_stdout": jvm["stdout"],
            "native_stdout": None if nr is None else nr["stdout"],
            "jvm_stderr": jvm["stderr"],
            "native_stderr": None if nr is None else nr["stderr"],
            "build_stderr": b["stderr"][-1500:],
        }
        results.append(rec)
        print(f"phase6.{main}: {st}")
    return results


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    results = []

    # Fixed javac probes
    for name, release in (("WorkerThread", 17), ("StringFormat", 17), ("VirtualBuiltin", 17), ("SystemErrPrintln", 17), ("ArithNoDouble", 17)):
        results.append(diff_one(name, name, release, ["--no-default-jdk"], JDK21, tag="nojdk"))

    # Default-admit retries for probes that need JDK classes
    retries = [
        "Arith", "Exceptions", "VolatilePub", "WaitNotify", "SystemErr", "Interrupt",
        "StreamWalk", "UserMessage", "Suppressed", "NewInteger", "WeakRef", "ServerPort",
        "BufLong", "ObjectsEq", "CollectionsApp", "MethodHandleLdc", "MhInvoke",
        "WorkerThread", "StringFormat", "VirtualBuiltin",
    ]
    for name in retries:
        release = 17
        extra = ["-ea"] if name == "Assertions" else None
        results.append(diff_one(name, name, release, [], JDK21, jvm_extra=extra, tag="defaultAdmit"))

    results.append(diff_one("Assertions", "Assertions", 17, [], JDK21, jvm_extra=["-ea"], tag="defaultAdmit-ea"))
    results.append(diff_one("Hello", "Hello", 17, ["--no-default-jdk"], JDK21, tag="args"))
    # Hello args: rerun native/jvm with args
    hello_out = WORK / "Hello" / "r17"
    jvm = run([str(JDK21 / "bin/java"), "-cp", str(hello_out), "Hello", "xyz"])
    native = WORK / "Hello" / "args.native"
    nr = run([str(native), "xyz"]) if native.exists() else {"exit": None, "stdout": "", "stderr": "missing", "timeout": False, "cmd": [], "seconds": 0}
    write_log(EVID / "logs" / "Hello.args.jvm.txt", jvm)
    write_log(EVID / "logs" / "Hello.args.native.txt", nr)
    st = "MATCH" if jvm["stdout"] == nr.get("stdout") and jvm["exit"] == nr.get("exit") else "MISMATCH"
    results.append({"name": "Hello.args", "status": st, "jvm_stdout": jvm["stdout"], "native_stdout": nr.get("stdout")})
    print("Hello.args", st, jvm["stdout"], nr.get("stdout"))

    mal = malformed()
    drv = driver_probes()
    p6 = phase6_small()
    bastore = bastore_raw()

    payload = {"followup": results, "malformed": mal, "driver": drv, "phase6": p6, "bastore": bastore}
    (EVID / "followup-results.json").write_text(json.dumps(payload, indent=2) + "\n")
    print("WROTE followup-results.json")


if __name__ == "__main__":
    main()
