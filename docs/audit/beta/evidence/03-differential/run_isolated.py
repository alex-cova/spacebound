#!/usr/bin/env python3
from __future__ import annotations
import json, shutil, subprocess, time
from pathlib import Path

ROOT = Path("/Users/alex/Developer/spacebound")
EVID = ROOT / "docs/audit/beta/evidence/03-differential"
SRC = EVID / "src"
WORK = Path("/tmp/sb-audit-diff3")
SB = ROOT / ".build/release/spacebound"
JDK21 = Path("/Users/alex/.sdkman/candidates/java/21.0.11-oracle")

PROBES = [
    ("PrintDouble", ["--no-default-jdk"]),
    ("ArrayListOnly", ["--no-default-jdk"]),
    ("ArrayListOnly", []),
    ("HashMapOnly", ["--no-default-jdk"]),
    ("HashMapOnly", []),
    ("FileIoOnly", ["--no-default-jdk"]),
    ("WeakRefSimple", ["--no-default-jdk"]),
    ("WeakRefSimple", []),
    ("ServerPortSimple", ["--no-default-jdk"]),
    ("BufSimple", ["--no-default-jdk"]),
    ("ExceptionsCaught", ["--no-default-jdk"]),
    ("UserMessageCaught", ["--no-default-jdk"]),
    ("SuppressedCaught", ["--no-default-jdk"]),
    ("NewIntegerOnly", ["--no-default-jdk"]),
    ("InterruptNoSleepName", ["--no-default-jdk"]),
    ("VolatileSimple", ["--no-default-jdk"]),
    ("Uncaught", ["--no-default-jdk"]),
    ("WorkerSimple", ["--no-default-jdk"]),
    ("WorkerSimple", []),
]


def run(cmd, timeout=30):
    t0 = time.time()
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
        return {"cmd": cmd, "exit": p.returncode, "stdout": p.stdout.decode("utf-8", "replace"),
                "stderr": p.stderr.decode("utf-8", "replace"), "seconds": round(time.time()-t0, 3), "timeout": False}
    except subprocess.TimeoutExpired as e:
        return {"cmd": cmd, "exit": None, "stdout": (e.stdout or b"").decode("utf-8","replace"),
                "stderr": ((e.stderr or b"").decode("utf-8","replace")+"\nTIMEOUT"),
                "seconds": round(time.time()-t0, 3), "timeout": True}


def write_log(path, r):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("CMD: "+" ".join(map(str,r["cmd"]))+f"\nEXIT: {r['exit']}\nSECONDS: {r['seconds']}\nTIMEOUT: {r['timeout']}\n----- STDOUT -----\n{r['stdout']}----- STDERR -----\n{r['stderr']}")


def classify(jvm, b, nr):
    if b["exit"] != 0: return "REJECTED"
    if nr is None: return "BUILD_OK_NO_RUN"
    if nr["timeout"] or jvm["timeout"]: return "TIMEOUT"
    if jvm["stdout"]==nr["stdout"] and jvm["stderr"]==nr["stderr"] and jvm["exit"]==nr["exit"]:
        return "MATCH"
    if jvm["exit"]==nr["exit"] and jvm["stdout"]==nr["stdout"]: return "STDERR_DIFF"
    if jvm["exit"]==nr["exit"] and jvm["stderr"]==nr["stderr"]: return "STDOUT_DIFF"
    return "MISMATCH"


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    results = []
    compiled = {}
    for name, extra in PROBES:
        tag = "nojdk" if extra else "defaultAdmit"
        if name not in compiled:
            out = WORK / name
            if out.exists(): shutil.rmtree(out)
            out.mkdir()
            c = run([str(JDK21/"bin/javac"), "--release", "17", "-d", str(out), str(SRC/f"{name}.java")])
            write_log(EVID/"logs"/f"{name}.iso.javac.txt", c)
            compiled[name] = (out, c)
        out, c = compiled[name]
        rec = {"name": name, "tag": tag, "javac_exit": c["exit"]}
        if c["exit"] != 0:
            rec["status"] = "JAVAC_FAIL"; rec["stderr"] = c["stderr"]
            results.append(rec); print(name, tag, "JAVAC_FAIL"); continue
        jvm = run([str(JDK21/"bin/java"), "-cp", str(out), name])
        write_log(EVID/"logs"/f"{name}.{tag}.iso.jvm.txt", jvm)
        native = WORK / f"{name}.{tag}.native"
        b = run([str(SB), "build", "-o", str(native), "--main-class", name, *extra, "--jdk", str(JDK21), str(out)], timeout=90)
        write_log(EVID/"logs"/f"{name}.{tag}.iso.build.txt", b)
        nr = None
        if b["exit"]==0 and native.exists():
            nr = run([str(native)])
            write_log(EVID/"logs"/f"{name}.{tag}.iso.native.txt", nr)
        rec.update({
            "status": classify(jvm,b,nr),
            "jvm_exit": jvm["exit"], "build_exit": b["exit"],
            "native_exit": None if nr is None else nr["exit"],
            "jvm_stdout": jvm["stdout"], "jvm_stderr": jvm["stderr"],
            "native_stdout": None if nr is None else nr["stdout"],
            "native_stderr": None if nr is None else nr["stderr"],
            "build_stderr": b["stderr"][-2500:],
        })
        results.append(rec)
        print(f"{name}/{tag}: {rec['status']} jvm={jvm['exit']} build={b['exit']} native={rec['native_exit']}")
    (EVID/"isolated-results.json").write_text(json.dumps(results, indent=2)+"\n")

if __name__ == "__main__":
    main()
