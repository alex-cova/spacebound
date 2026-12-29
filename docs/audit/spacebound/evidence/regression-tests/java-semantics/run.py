#!/usr/bin/env python3
"""JVM-vs-native differential harness for Spacebound (audit Phase 9: Java semantics).

Every program is src/<Name>.java (main class <Name>, default package). Optional
directives in the first 15 lines of the file:

    // sb-flags: --reflection=full        extra spacebound build flags (all modes)
    // javac-flags: -g                    extra javac flags
    // args: a b c                        program arguments (JVM and native)
    // modes: default release             restrict the build modes
    // no-gc-stress                       skip the GC-stress run
    // run-timeout: 60                    seconds per run (default 60)

For each program the harness compiles with `javac --release 21`, runs it twice
on the JVM (the second run only checks that the program is deterministic),
builds it with Spacebound in each mode with --no-cache -j 6, runs the native
binary, and compares stdout, stderr and the exit status byte for byte. Nothing
is normalized. After a successful default build it also runs that binary with
SPACEBOUND_GC_STRESS=<n> (mode name "gcstress").

Usage:
    run.py --sb /path/to/spacebound --java-home /path/to/jdk21 [--work DIR]
           [--programs A,B] [--modes default,dev,release,javair-release]
           [--gc-stress 200] [--jobs 1]

Writes <work>/results.tsv and <work>/results.json, plus every captured stream
under <work>/<program>/. Copy the two result files next to this script to
publish them. Exit status 0 when every check matched, 1 otherwise.
"""
import argparse
import concurrent.futures
import json
import os
import shlex
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE / "src"

MODES = {
    "default": [],
    "dev": ["--dev"],
    "release": ["--release"],
    "javair-release": ["--java-ir", "--release"],
}
DEFAULT_MODES = ["default", "dev", "release", "javair-release"]


def directives(path):
    d = {"sb-flags": [], "javac-flags": [], "args": [], "modes": None,
         "gc-stress": True, "run-timeout": 60}
    with open(path, encoding="utf-8") as f:
        for _, line in zip(range(15), f):
            line = line.strip()
            if not line.startswith("//"):
                continue
            body = line[2:].strip()
            for key in ("sb-flags", "javac-flags", "args", "modes", "run-timeout"):
                if body.startswith(key + ":"):
                    value = body[len(key) + 1:].strip()
                    if key == "run-timeout":
                        d[key] = int(value)
                    else:
                        d[key] = shlex.split(value)
            if body == "no-gc-stress":
                d["gc-stress"] = False
    return d


def run(cmd, cwd, timeout, env=None, stdout_path=None, stderr_path=None):
    start = time.time()
    try:
        p = subprocess.run(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout)
        out, err, code, timed_out = p.stdout, p.stderr, p.returncode, False
    except subprocess.TimeoutExpired as e:
        out, err, code, timed_out = e.stdout or b"", e.stderr or b"", None, True
    elapsed = time.time() - start
    if stdout_path:
        Path(stdout_path).write_bytes(out)
    if stderr_path:
        Path(stderr_path).write_bytes(err)
    return out, err, code, timed_out, elapsed


def first_diff(a, b):
    al, bl = a.decode("utf-8", "replace").splitlines(), b.decode("utf-8", "replace").splitlines()
    for i in range(max(len(al), len(bl))):
        x = al[i] if i < len(al) else "<EOF>"
        y = bl[i] if i < len(bl) else "<EOF>"
        if x != y:
            return f"line {i + 1}: jvm={x[:160]!r} native={y[:160]!r}"
    return ""


def process(name, args, sb, java_home, work):
    src = SRC / f"{name}.java"
    d = directives(src)
    pdir = work / name
    cls = pdir / "classes"
    cls.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    env["JAVA_HOME"] = java_home
    env["PATH"] = f"{java_home}/bin:" + env.get("PATH", "")
    env.pop("SPACEBOUND_GC_STRESS", None)
    env.pop("SPACEBOUND_GC_VERIFY", None)
    env.pop("SPACEBOUND_CACHE_DIR", None)
    rows = []

    def row(mode, **kw):
        r = {"program": name, "mode": mode, "build": "", "build_s": "",
             "jvm_exit": "", "native_exit": "", "stdout_match": "",
             "stderr_match": "", "exit_match": "", "verdict": "", "detail": ""}
        r.update(kw)
        rows.append(r)
        return r

    javac = [f"{java_home}/bin/javac", "--release", "21", "-encoding", "UTF-8",
             "-d", str(cls)] + d["javac-flags"] + [str(src)]
    out, err, code, _, _ = run(javac, pdir, 300, env, pdir / "javac.out", pdir / "javac.err")
    if code != 0:
        row("javac", verdict="JAVAC-FAIL", detail=err.decode()[:300])
        return rows
    jcmd = [f"{java_home}/bin/java", "-cp", str(cls), name] + d["args"]
    jout, jerr, jcode, jto, _ = run(jcmd, pdir, d["run-timeout"] * 2, env,
                                    pdir / "jvm.stdout", pdir / "jvm.stderr")
    (pdir / "jvm.exit").write_text(f"{jcode}\n")
    jout2, jerr2, jcode2, _, _ = run(jcmd, pdir, d["run-timeout"] * 2, env)
    if jto or (jout, jerr, jcode) != (jout2, jerr2, jcode2):
        row("jvm", jvm_exit=jcode, verdict="JVM-NONDETERMINISTIC",
            detail=first_diff(jout, jout2) or first_diff(jerr, jerr2))
        return rows

    modes = [m for m in args.modes if d["modes"] is None or m in d["modes"]]
    for mode in modes:
        mdir = pdir / mode
        mdir.mkdir(exist_ok=True)
        exe = mdir / "prog"
        if exe.exists():
            exe.unlink()
        bcmd = [sb, "build"] + MODES[mode] + d["sb-flags"] + [
            "--no-cache", "-j", "6", "--jdk", java_home, "--main-class", name,
            "-o", str(exe), str(cls)]
        (mdir / "build.cmd").write_text(shlex.join(bcmd) + "\n")
        bout, berr, bcode, bto, bsec = run(bcmd, mdir, args.build_timeout, env,
                                           mdir / "build.stdout", mdir / "build.stderr")
        if bto or bcode != 0:
            status = "timeout" if bto else f"fail({bcode})"
            diag = (berr or bout).decode("utf-8", "replace").strip().splitlines()
            row(mode, build=status, build_s=f"{bsec:.1f}", jvm_exit=jcode,
                verdict="BUILD-FAIL", detail=(diag[0] if diag else "")[:300])
            continue
        runs = [(mode, {})]
        if mode == "default" and d["gc-stress"] and args.gc_stress > 0:
            runs.append(("gcstress", {"SPACEBOUND_GC_STRESS": str(args.gc_stress)}))
        for rmode, extra in runs:
            renv = dict(env)
            renv.update(extra)
            tag = "" if rmode == mode else "." + rmode
            nout, nerr, ncode, nto, nsec = run(
                [str(exe)] + d["args"], pdir, d["run-timeout"], renv,
                mdir / f"native{tag}.stdout", mdir / f"native{tag}.stderr")
            (mdir / f"native{tag}.exit").write_text(f"{ncode}\n")
            so, se, ex = nout == jout, nerr == jerr, ncode == jcode
            if nto:
                verdict = "TIMEOUT"
            elif so and se and ex:
                verdict = "PASS"
            elif ncode is not None and ncode < 0:
                verdict = f"CRASH(signal {-ncode})"
            elif not so or not ex:
                verdict = "MISMATCH"
            else:
                verdict = "STDERR-ONLY"
            detail = ""
            if not so:
                detail = "stdout " + first_diff(jout, nout)
            elif not se:
                detail = "stderr " + first_diff(jerr, nerr)
            elif not ex:
                detail = f"exit jvm={jcode} native={ncode}"
            row(rmode, build="ok", build_s=f"{bsec:.1f}" if rmode == mode else "",
                jvm_exit=jcode, native_exit=ncode, stdout_match=so,
                stderr_match=se, exit_match=ex, verdict=verdict,
                detail=detail, run_s=f"{nsec:.2f}")
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sb", required=True)
    ap.add_argument("--java-home", required=True)
    ap.add_argument("--work", default="/tmp/sb-audit/javasem/work")
    ap.add_argument("--programs", default="")
    ap.add_argument("--modes", default=",".join(DEFAULT_MODES))
    ap.add_argument("--gc-stress", type=int, default=200)
    ap.add_argument("--build-timeout", type=int, default=900)
    ap.add_argument("--jobs", type=int, default=1,
                    help="programs processed at once (each build uses -j 6)")
    ap.add_argument("--results", default="results")
    args = ap.parse_args()
    args.modes = [m for m in args.modes.split(",") if m]
    for m in args.modes:
        if m not in MODES:
            sys.exit(f"unknown mode {m}")
    work = Path(args.work)
    work.mkdir(parents=True, exist_ok=True)
    names = sorted(p.stem for p in SRC.glob("*.java"))
    if args.programs:
        wanted = args.programs.split(",")
        names = [n for n in names if n in wanted]
    rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = {ex.submit(process, n, args, args.sb, args.java_home, work): n for n in names}
        for f in concurrent.futures.as_completed(futs):
            for r in f.result():
                rows.append(r)
                print(f"{r['program']:<22} {r['mode']:<15} {r['verdict']:<18} {r['detail'][:150]}",
                      flush=True)
    rows.sort(key=lambda r: (r["program"], list(MODES).index(r["mode"]) if r["mode"] in MODES else 9))
    cols = ["program", "mode", "build", "build_s", "run_s", "jvm_exit", "native_exit",
            "stdout_match", "stderr_match", "exit_match", "verdict", "detail"]
    with open(work / f"{args.results}.tsv", "w", encoding="utf-8") as f:
        f.write("\t".join(cols) + "\n")
        for r in rows:
            f.write("\t".join(str(r.get(c, "")).replace("\t", " ").replace("\n", " ") for c in cols) + "\n")
    with open(work / f"{args.results}.json", "w", encoding="utf-8") as f:
        json.dump(rows, f, indent=1, default=str)
    counts = {}
    for r in rows:
        counts[r["verdict"]] = counts.get(r["verdict"], 0) + 1
    print("summary:", json.dumps(counts, sort_keys=True))
    sys.exit(0 if all(r["verdict"] == "PASS" for r in rows) else 1)


if __name__ == "__main__":
    main()
