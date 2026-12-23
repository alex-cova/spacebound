#!/usr/bin/env python3
"""JVM vs Spacebound differential harness. Writes only under docs/audit/beta/evidence."""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path("/Users/alex/Developer/spacebound")
EVID = ROOT / "docs/audit/beta/evidence/03-differential"
SRC = EVID / "src"
WORK = Path("/tmp/sb-audit-diff")
SB = ROOT / ".build/release/spacebound"
JDK21 = Path("/Users/alex/.sdkman/candidates/java/21.0.11-oracle")
JDK25 = Path("/Users/alex/.sdkman/candidates/java/25.0.5.1+2-tem")

PROBES = [
    # name, main, release, extra javac args, spacebound extra args, category
    ("Hello", "Hello", 17, [], ["--no-default-jdk"], "language"),
    ("Arith", "Arith", 17, [], ["--no-default-jdk"], "language"),
    ("Arrays", "Arrays", 17, [], ["--no-default-jdk"], "language"),
    ("Switches", "Switches", 17, [], ["--no-default-jdk"], "language"),
    ("Recursion", "Recursion", 17, [], ["--no-default-jdk"], "language"),
    ("Oop", "Oop", 17, [], ["--no-default-jdk"], "oop"),
    ("Clinit", "Clinit", 17, [], ["--no-default-jdk"], "oop"),
    ("Exceptions", "Exceptions", 17, [], ["--no-default-jdk"], "exceptions"),
    ("Modern", "Modern", 21, [], ["--no-default-jdk"], "modern"),
    ("SyncRace", "SyncRace", 17, [], ["--no-default-jdk"], "concurrency"),
    ("VolatilePub", "VolatilePub", 17, [], ["--no-default-jdk"], "concurrency"),
    ("WorkerThread", "WorkerThread", 17, [], ["--no-default-jdk"], "concurrency"),
    ("WaitNotify", "WaitNotify", 17, [], ["--no-default-jdk"], "concurrency"),
    ("SystemErr", "SystemErr", 17, [], ["--no-default-jdk"], "silent-stub"),
    ("Assertions", "Assertions", 17, [], ["--no-default-jdk"], "silent-stub"),
    ("Interrupt", "Interrupt", 17, [], ["--no-default-jdk"], "silent-stub"),
    ("CloseSide", "CloseSide", 17, [], ["--no-default-jdk"], "silent-stub"),
    ("StreamWalk", "StreamWalk", 17, [], ["--no-default-jdk"], "silent-stub"),
    ("ConcatNull", "ConcatNull", 17, [], ["--no-default-jdk"], "runtime"),
    ("UserMessage", "UserMessage", 17, [], ["--no-default-jdk"], "runtime"),
    ("Suppressed", "Suppressed", 17, [], ["--no-default-jdk"], "runtime"),
    ("StringFormat", "StringFormat", 17, [], ["--no-default-jdk"], "runtime"),
    ("ByteStore", "ByteStore", 17, [], ["--no-default-jdk"], "runtime"),
    ("NewInteger", "NewInteger", 17, [], ["--no-default-jdk"], "runtime"),
    ("InstanceofClass", "InstanceofClass", 17, [], ["--no-default-jdk"], "runtime"),
    ("VirtualBuiltin", "VirtualBuiltin", 17, [], ["--no-default-jdk"], "runtime"),
    ("AtomicCas", "AtomicCas", 17, [], ["--no-default-jdk"], "runtime"),
    ("WeakRef", "WeakRef", 17, [], ["--no-default-jdk"], "runtime"),
    ("ServerPort", "ServerPort", 17, [], ["--no-default-jdk"], "runtime"),
    ("BufLong", "BufLong", 17, [], ["--no-default-jdk"], "runtime"),
    ("ObjectsEq", "ObjectsEq", 17, [], ["--no-default-jdk"], "driver"),
    ("StringValueOf", "StringValueOf", 17, [], ["--no-default-jdk"], "driver"),
    ("StaticClinit", "StaticClinit", 17, [], [], "driver"),
    ("CollectionsApp", "CollectionsApp", 17, [], [], "cli"),
    ("MethodHandleLdc", "MethodHandleLdc", 17, [], ["--no-default-jdk"], "unsupported"),
    ("AltMeta", "AltMeta", 17, [], ["--no-default-jdk"], "unsupported"),
    ("MhInvoke", "MhInvoke", 17, [], ["--no-default-jdk"], "unsupported"),
]


def run(cmd, cwd=None, env=None, timeout=60):
    started = time.time()
    try:
        p = subprocess.run(
            cmd,
            cwd=cwd,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
        )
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
            "stderr": (e.stderr or b"").decode("utf-8", "replace") + "\nTIMEOUT",
            "seconds": round(time.time() - started, 3),
            "timeout": True,
        }


def write_log(path: Path, result: dict):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        "CMD: "
        + " ".join(result["cmd"])
        + f"\nEXIT: {result['exit']}\nSECONDS: {result['seconds']}\nTIMEOUT: {result['timeout']}\n"
        + "----- STDOUT -----\n"
        + result["stdout"]
        + "----- STDERR -----\n"
        + result["stderr"]
    )


def classify(jvm, native_build, native_run):
    if native_build["exit"] != 0:
        return "REJECTED"
    if native_run is None:
        return "BUILD_OK_NO_RUN"
    if native_run["timeout"] or jvm["timeout"]:
        return "TIMEOUT"
    same = (
        jvm["stdout"] == native_run["stdout"]
        and jvm["stderr"] == native_run["stderr"]
        and jvm["exit"] == native_run["exit"]
    )
    if same:
        return "MATCH"
    stdout_same = jvm["stdout"] == native_run["stdout"]
    stderr_same = jvm["stderr"] == native_run["stderr"]
    exit_same = jvm["exit"] == native_run["exit"]
    if stdout_same and exit_same and not stderr_same:
        return "STDERR_DIFF"
    if stderr_same and exit_same and not stdout_same:
        return "STDOUT_DIFF"
    return "MISMATCH"


def compile_probe(name, main, release, extra, jdk: Path, outdir: Path):
    javac = str(jdk / "bin/javac")
    src = SRC / f"{name}.java"
    outdir.mkdir(parents=True, exist_ok=True)
    cmd = [javac, "--release", str(release), "-d", str(outdir), *extra, str(src)]
    return run(cmd)


def jvm_run(main, cp: Path, jdk: Path, extra=None, timeout=30):
    java = str(jdk / "bin/java")
    cmd = [java, "-cp", str(cp), *(extra or []), main]
    return run(cmd, timeout=timeout)


def sb_build(main, cp: Path, outbin: Path, extra, jdk_home: Path | None):
    cmd = [str(SB), "build", "-o", str(outbin), "--main-class", main, *extra]
    if jdk_home is not None:
        cmd += ["--jdk", str(jdk_home)]
    cmd.append(str(cp))
    return run(cmd, timeout=120)


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    results = []
    env_note = {
        "spacebound": str(SB),
        "jdk21": str(JDK21),
        "jdk25": str(JDK25),
    }
    (EVID / "harness-env.json").write_text(json.dumps(env_note, indent=2) + "\n")

    for name, main_cls, release, javac_extra, sb_extra, category in PROBES:
        rec = {"name": name, "category": category, "release": release, "sb_extra": sb_extra}
        outdir = WORK / name / f"r{release}"
        if outdir.exists():
            shutil.rmtree(outdir)
        javac_jdk = JDK21 if release <= 21 else JDK25
        # Host javac 25 can emit 17/21 with --release; use JDK 21 for 17/21 and Temurin 25 for 25.
        if release == 25:
            javac_jdk = JDK25
        c = compile_probe(name, main_cls, release, javac_extra, javac_jdk, outdir)
        write_log(EVID / "logs" / f"{name}.r{release}.javac.txt", c)
        rec["javac_exit"] = c["exit"]
        if c["exit"] != 0:
            rec["status"] = "JAVAC_FAIL"
            rec["javac_stderr"] = c["stderr"]
            results.append(rec)
            print(f"{name}: JAVAC_FAIL")
            continue

        jvm_extra = ["-ea"] if name == "Assertions" else None
        jvm = jvm_run(main_cls, outdir, javac_jdk, extra=jvm_extra, timeout=20)
        write_log(EVID / "logs" / f"{name}.r{release}.jvm.txt", jvm)
        rec["jvm_exit"] = jvm["exit"]

        native = WORK / name / f"{name}.native"
        jdk_home = JDK21 if "--no-default-jdk" not in sb_extra else None
        # default-admit probes need a jmod JDK
        if "--no-default-jdk" not in sb_extra:
            jdk_home = JDK21
        b = sb_build(main_cls, outdir, native, sb_extra, jdk_home if jdk_home else JDK21)
        write_log(EVID / "logs" / f"{name}.r{release}.build.txt", b)
        rec["build_exit"] = b["exit"]
        rec["build_stderr"] = b["stderr"][-2000:]
        native_run = None
        if b["exit"] == 0 and native.exists():
            native_extra_env = None
            native_run = run([str(native)], timeout=20)
            write_log(EVID / "logs" / f"{name}.r{release}.native.txt", native_run)
            rec["native_exit"] = native_run["exit"]
        rec["status"] = classify(jvm, b, native_run)
        rec["jvm_stdout"] = jvm["stdout"]
        rec["jvm_stderr"] = jvm["stderr"]
        if native_run:
            rec["native_stdout"] = native_run["stdout"]
            rec["native_stderr"] = native_run["stderr"]
        results.append(rec)
        print(f"{name}: {rec['status']} jvm_exit={jvm['exit']} build={b['exit']} native={None if not native_run else native_run['exit']}")

        # Extra: Hello also with default admit and with --release 21/25 class files
        if name == "Hello":
            for rel, jdk in ((21, JDK21), (25, JDK25)):
                out2 = WORK / name / f"r{rel}"
                if out2.exists():
                    shutil.rmtree(out2)
                c2 = compile_probe(name, main_cls, rel, [], jdk, out2)
                write_log(EVID / "logs" / f"Hello.r{rel}.javac.txt", c2)
                j2 = jvm_run(main_cls, out2, jdk)
                write_log(EVID / "logs" / f"Hello.r{rel}.jvm.txt", j2)
                n2 = WORK / name / f"Hello.r{rel}.native"
                b2 = sb_build(main_cls, out2, n2, ["--no-default-jdk"], JDK21)
                write_log(EVID / "logs" / f"Hello.r{rel}.build.txt", b2)
                nr2 = run([str(n2)], timeout=10) if b2["exit"] == 0 else None
                if nr2:
                    write_log(EVID / "logs" / f"Hello.r{rel}.native.txt", nr2)
                st = classify(j2, b2, nr2) if c2["exit"] == 0 else "JAVAC_FAIL"
                results.append(
                    {
                        "name": f"Hello.release{rel}",
                        "category": "language",
                        "release": rel,
                        "status": st,
                        "javac_exit": c2["exit"],
                        "build_exit": b2["exit"],
                        "jvm_exit": j2["exit"],
                        "native_exit": None if not nr2 else nr2["exit"],
                    }
                )
                print(f"Hello.release{rel}: {st}")

            # default admit hello
            n3 = WORK / name / "Hello.defaultjdk.native"
            b3 = sb_build(main_cls, outdir, n3, [], JDK21)
            write_log(EVID / "logs" / "Hello.defaultjdk.build.txt", b3)
            nr3 = run([str(n3)], timeout=10) if b3["exit"] == 0 else None
            if nr3:
                write_log(EVID / "logs" / "Hello.defaultjdk.native.txt", nr3)
            st = classify(jvm, b3, nr3)
            results.append(
                {
                    "name": "Hello.defaultAdmit.jdk21",
                    "category": "driver",
                    "status": st,
                    "build_exit": b3["exit"],
                    "build_stderr": b3["stderr"][-2000:],
                    "native_exit": None if not nr3 else nr3["exit"],
                    "jvm_stdout": jvm["stdout"],
                    "native_stdout": None if not nr3 else nr3["stdout"],
                }
            )
            print(f"Hello.defaultAdmit.jdk21: {st}")

            # default admit with Temurin 25 (no jmods)
            n4 = WORK / name / "Hello.temurin25.native"
            b4 = sb_build(main_cls, outdir, n4, [], JDK25)
            write_log(EVID / "logs" / "Hello.temurin25.build.txt", b4)
            results.append(
                {
                    "name": "Hello.defaultAdmit.temurin25",
                    "category": "driver",
                    "status": "REJECTED" if b4["exit"] != 0 else "BUILD_OK",
                    "build_exit": b4["exit"],
                    "build_stderr": b4["stderr"][-2000:],
                }
            )
            print(f"Hello.defaultAdmit.temurin25: build={b4['exit']}")

    (EVID / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    summary = {}
    for r in results:
        summary.setdefault(r["status"], []).append(r["name"])
    (EVID / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print("SUMMARY", json.dumps({k: len(v) for k, v in summary.items()}))


if __name__ == "__main__":
    main()
