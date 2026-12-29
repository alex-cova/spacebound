#!/usr/bin/env python3
"""Spacebound compile-time benchmark harness (audit 2026-12-29).

Builds synthetic workloads (../generators/genjava.py) or prepared inputs,
runs Spacebound in controlled compiler-cache states, and records one JSON
object per run in <results>/runs.jsonl.

Measured per run: wall time, user+sys CPU of the whole process tree (from
wait4, which on macOS also accounts waited-for descendants such as clang),
tree peak RSS (wait4 ru_maxrss), the compiler's own peak RSS and phase
timings (--stats-json), executable size, stripped and compressed sizes, and
optionally temp-disk peak and application runtime.

The OS page cache is not controlled (purging it needs root); every run is
"OS-cache warm" after the first touch of an input. Compiler cache state is
controlled explicitly:
  cold      fresh empty --cache-dir
  nocache   --no-cache
  nochange  rebuild with the same cache, inputs and -o
  altout    same cache and inputs, a new -o (module index + object reuse, relink)
  edit:<e>  warm cache from the baseline, inputs with one edit applied

Example:
  bench.py --sb /tmp/sb-audit/build-release/release/spacebound \
      --jdk ~/.sdkman/candidates/java/21.0.11-oracle --results out \
      workload classes --n 1000 --reps 5 --scenarios cold,nochange,altout,edit:body
"""
import argparse
import filecmp
import json
import math
import os
import shutil
import statistics
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
GEN = os.path.join(HERE, "..", "generators", "genjava.py")


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def run_measured(cmd, env=None, cwd=None, stdout_path=None, stderr_path=None, sample_dir=None):
    """Run cmd; return wall, cpu (tree), max rss (tree), status."""
    out = open(stdout_path or os.devnull, "wb")
    err = open(stderr_path or os.devnull, "wb")
    peak = {"bytes": 0}
    stop = threading.Event()

    def sampler():
        while not stop.is_set():
            total = 0
            for root, _dirs, files in os.walk(sample_dir):
                for f in files:
                    try:
                        total += os.lstat(os.path.join(root, f)).st_size
                    except OSError:
                        pass
            peak["bytes"] = max(peak["bytes"], total)
            stop.wait(0.25)

    thread = None
    if sample_dir:
        thread = threading.Thread(target=sampler, daemon=True)
        thread.start()
    t0 = time.perf_counter()
    p = subprocess.Popen(cmd, env=env, cwd=cwd, stdout=out, stderr=err)
    _pid, status, ru = os.wait4(p.pid, 0)
    wall = time.perf_counter() - t0
    p.returncode = os.waitstatus_to_exitcode(status)
    stop.set()
    if thread:
        thread.join()
    out.close()
    err.close()
    return {
        "wall_s": wall,
        "user_s": ru.ru_utime,
        "sys_s": ru.ru_stime,
        "cpu_s": ru.ru_utime + ru.ru_stime,
        "tree_max_rss_bytes": ru.ru_maxrss,  # bytes on macOS
        "exit": p.returncode,
        "temp_peak_bytes": peak["bytes"] if sample_dir else None,
    }


def dir_size(path):
    total, files = 0, 0
    for root, _dirs, names in os.walk(path):
        for f in names:
            try:
                total += os.lstat(os.path.join(root, f)).st_size
                files += 1
            except OSError:
                pass
    return total, files


def sizes(binary):
    info = {"bytes": os.path.getsize(binary)}
    stripped = binary + ".stripped"
    subprocess.run(["strip", "-o", stripped, binary], stderr=subprocess.DEVNULL)
    if os.path.exists(stripped):
        info["stripped_bytes"] = os.path.getsize(stripped)
        os.remove(stripped)
    gz = subprocess.run(["gzip", "-9", "-c", binary], stdout=subprocess.PIPE).stdout
    info["gzip9_bytes"] = len(gz)
    xz = subprocess.run(["xz", "-9", "-c", binary], stdout=subprocess.PIPE).stdout
    info["xz9_bytes"] = len(xz)
    return info


def run_app(binary, reps, timeout=120):
    walls, rss, out = [], [], None
    for _ in range(reps):
        t0 = time.perf_counter()
        p = subprocess.Popen([binary], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        stdout, _stderr = p.communicate(timeout=timeout)
        walls.append(time.perf_counter() - t0)
        out = stdout.decode(errors="replace").strip()
    # One more run under wait4 for peak RSS.
    p = subprocess.Popen([binary], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    _pid, _status, ru = os.wait4(p.pid, 0)
    return {"stdout_last_line": out.splitlines()[-1] if out else "", "wall": summarize(walls),
            "max_rss_bytes": ru.ru_maxrss}


def summarize(values):
    v = sorted(values)
    if not v:
        return {}
    s = {"n": len(v), "median": statistics.median(v), "min": v[0], "max": v[-1],
         "mean": statistics.fmean(v)}
    if len(v) > 1:
        s["stdev"] = statistics.stdev(v)
        s["cv"] = s["stdev"] / s["mean"] if s["mean"] else 0
    if len(v) >= 20:
        s["p95"] = v[min(len(v) - 1, math.ceil(0.95 * len(v)) - 1)]
    return s


class Workload:
    """A prepared input: class dirs/jars + main class + JVM reference output."""

    def __init__(self, root, inputs, main, java_out, gen_args=None, src_root=None):
        self.root = root
        self.inputs = inputs
        self.main = main
        self.java_out = java_out
        self.gen_args = gen_args
        self.src_root = src_root


def javac(jdk, sources, outdir, classpath=None):
    os.makedirs(outdir, exist_ok=True)
    argfile = outdir + ".sources"
    with open(argfile, "w") as f:
        f.write("\n".join(sources))
    cmd = [f"{jdk}/bin/javac", "-J-Xmx8g", "--release", "21", "-nowarn", "-d", outdir]
    if classpath:
        cmd += ["-cp", classpath]
    cmd.append("@" + argfile)
    t0 = time.perf_counter()
    subprocess.run(cmd, check=True, stderr=subprocess.DEVNULL)
    os.remove(argfile)
    return time.perf_counter() - t0


def java_sources(tree):
    out = []
    for root, _d, files in os.walk(tree):
        out += [os.path.join(root, f) for f in files if f.endswith(".java")]
    return sorted(out)


def jar(jdk, classes_dir, jar_path):
    subprocess.run([f"{jdk}/bin/jar", "--create", "--file", jar_path, "-C", classes_dir, "."], check=True)


def prepare(kind, n, reachable, work, jdk, packaging="dir"):
    """Generate + javac a workload. packaging: dir | jar."""
    tag = f"{kind}-{n}" + (f"-r{reachable}" if reachable != 1.0 else "") + (f"-{packaging}" if packaging != "dir" else "")
    root = os.path.join(work, tag)
    meta_path = os.path.join(root, "workload.json")
    if os.path.exists(meta_path):
        meta = json.load(open(meta_path))
        return Workload(root, meta["inputs"], meta["main"], meta["java_out"], meta.get("gen_args"), meta.get("src_root"))
    gen_root = os.path.join(root, "gen")
    shutil.rmtree(root, ignore_errors=True)
    os.makedirs(root)
    gen_args = ["--n", str(n), "--reachable", str(reachable)]
    main = subprocess.run([sys.executable, GEN, kind, gen_root] + gen_args, check=True,
                          stdout=subprocess.PIPE).stdout.decode().strip()
    inputs = []
    javac_s = 0.0
    if kind in ("deps", "biglib"):
        dep_jars = []
        for d in sorted(x for x in os.listdir(gen_root) if x.startswith("dep")):
            cdir = os.path.join(root, "classes-" + d)
            javac_s += javac(jdk, java_sources(os.path.join(gen_root, d, "src")), cdir)
            jp = os.path.join(root, d + ".jar")
            jar(jdk, cdir, jp)
            dep_jars.append(jp)
        cdir = os.path.join(root, "classes-app")
        javac_s += javac(jdk, java_sources(os.path.join(gen_root, "app", "src")), cdir,
                         classpath=":".join(dep_jars))
        inputs = [cdir] + dep_jars
        cp = ":".join(inputs)
        src_root = os.path.join(gen_root, "app", "src")
    else:
        cdir = os.path.join(root, "classes")
        javac_s += javac(jdk, java_sources(os.path.join(gen_root, "src")), cdir)
        if packaging == "jar":
            jp = os.path.join(root, "app.jar")
            jar(jdk, cdir, jp)
            inputs = [jp]
        else:
            inputs = [cdir]
        cp = cdir
        src_root = os.path.join(gen_root, "src")
    java_out = subprocess.run([f"{jdk}/bin/java", "-cp", cp, main], stdout=subprocess.PIPE,
                              check=True).stdout.decode().strip()
    nclasses = sum(1 for r, _d, fs in os.walk(root) for f in fs if f.endswith(".class"))
    meta = {"kind": kind, "n": n, "reachable": reachable, "packaging": packaging, "inputs": inputs,
            "main": main, "java_out": java_out, "javac_s": javac_s, "class_files": nclasses,
            "gen_args": gen_args, "src_root": src_root}
    json.dump(meta, open(meta_path, "w"), indent=2)
    return Workload(root, inputs, main, java_out, gen_args, src_root)


EDIT_EXTRA = {"constant": 1}  # constant edits also recompile C_{k+1}, which inlines C_k.K


def prepare_edit(w, kind, edit, jdk):
    """Return (edited input dir, expected JVM output) for an edit of a `classes` workload."""
    edir = os.path.join(w.root, f"edit-{edit}")
    meta_path = edir + ".json"
    if os.path.exists(meta_path):
        return json.load(open(meta_path))
    gen_root = os.path.join(w.root, f"gen-{edit}")
    shutil.rmtree(gen_root, ignore_errors=True)
    subprocess.run([sys.executable, GEN, kind, gen_root] + w.gen_args + ["--edit", edit], check=True,
                   stdout=subprocess.DEVNULL)
    base_src = w.src_root
    new_src = os.path.join(gen_root, "src")
    changed = []
    for path in java_sources(new_src):
        rel = os.path.relpath(path, new_src)
        old = os.path.join(base_src, rel)
        if not os.path.exists(old) or not filecmp.cmp(old, path, shallow=False):
            changed.append(path)
    if edit == "constant":
        # The class that reads the constant must be recompiled too.
        n = int(w.gen_args[1])
        k = n // 2
        nxt = os.path.join(new_src, "bench", f"p{(k + 1) // 1000}", f"C{k + 1}.java")
        if os.path.exists(nxt) and nxt not in changed:
            changed.append(nxt)
    base_classes = w.inputs[0]
    shutil.rmtree(edir, ignore_errors=True)
    subprocess.run(["cp", "-c", "-R", base_classes, edir], check=True)
    javac(jdk, changed, edir, classpath=base_classes)
    java_out = subprocess.run([f"{jdk}/bin/java", "-cp", edir, w.main], stdout=subprocess.PIPE,
                              check=True).stdout.decode().strip()
    changed_classes = []
    for root, _d, files in os.walk(edir):
        for f in files:
            p = os.path.join(root, f)
            rel = os.path.relpath(p, edir)
            o = os.path.join(base_classes, rel)
            if not os.path.exists(o) or not filecmp.cmp(o, p, shallow=False):
                changed_classes.append(rel)
    meta = {"dir": edir, "java_out": java_out, "changed_sources": [os.path.relpath(c, new_src) for c in changed],
            "changed_classes": sorted(changed_classes)}
    json.dump(meta, open(meta_path, "w"), indent=2)
    return meta


def sb_build(args, w, inputs, out_bin, cache, extra, label, rec_base, results, run_app_reps=0,
             sample_temp=False, expect=None):
    stats_path = out_bin + ".stats.json"
    if os.path.exists(stats_path):
        os.remove(stats_path)
    env = dict(os.environ)
    env["JAVA_HOME"] = args.jdk
    env["PATH"] = f"{args.jdk}/bin:" + env.get("PATH", "")
    tmp = os.path.join(args.work, "tmp-" + label.replace(":", "_"))
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    env["TMPDIR"] = tmp + "/"
    cmd = [args.sb, "build", "--jdk", args.jdk, "--main-class", w.main, "-o", out_bin,
           "--stats-json", stats_path]
    if cache == "none":
        cmd.append("--no-cache")
    else:
        cmd += ["--cache-dir", cache]
    cmd += extra + inputs
    load_before = os.getloadavg()
    m = run_measured(cmd, env=env, stdout_path=out_bin + ".stdout", stderr_path=out_bin + ".stderr",
                     sample_dir=tmp if sample_temp else None)
    rec = dict(rec_base)
    rec.update({"label": label, "cmd": " ".join(cmd), "loadavg_before": load_before,
                "time": time.strftime("%Y-%m-%dT%H:%M:%S"), **m})
    if m["exit"] != 0:
        try:
            rec["stderr_tail"] = open(out_bin + ".stderr", errors="replace").read()[-1500:]
        except OSError:
            pass
    if os.path.exists(stats_path):
        st = json.load(open(stats_path))
        rec["stats"] = {k: st.get(k) for k in [
            "up_to_date", "classes", "classes_loaded", "classes_parsed", "methods_reachable", "methods_analyzed",
            "methods_emitted", "modules_regenerated", "modules_reused", "objects_compiled", "ir_bytes_generated",
            "clang_processes", "clang_ir_batches", "peak_rss_bytes", "output_bytes", "module_miss_reasons",
            "reachability_summary_hits", "reachability_summary_misses", "reachability_outer_passes",
            "clang_compile_sum_seconds", "clang_line_table_sum_seconds", "clang_cache_store_sum_seconds",
            "stack_objects_placed", "metadata_modules", "cache_layers", "jdk_classes_compiled_count",
            "link_skipped", "opt_level", "profile"]}
        rec["stats"]["jdk_classes_compiled_count"] = len(st.get("jdk_classes_compiled") or [])
        rec["seconds"] = st.get("seconds")
    if m["exit"] == 0 and os.path.exists(out_bin):
        rec["size"] = sizes(out_bin)
        if run_app_reps or expect is not None:
            app = run_app(out_bin, max(1, run_app_reps))
            rec["app"] = app
            if expect is not None:
                rec["output_matches_jvm"] = app["stdout_last_line"] == expect.splitlines()[-1]
    if cache not in ("none", None) and os.path.isdir(cache):
        rec["cache_bytes"], rec["cache_files"] = dir_size(cache)
    shutil.rmtree(tmp, ignore_errors=True)
    with open(results, "a") as f:
        f.write(json.dumps(rec) + "\n")
    log(f"  {label}: exit {m['exit']} wall {m['wall_s']:.3f}s cpu {m['cpu_s']:.2f}s"
        f" rss {m['tree_max_rss_bytes'] / 1e6:.0f}MB"
        + (f" match={rec.get('output_matches_jvm')}" if 'output_matches_jvm' in rec else ""))
    return rec


def cmd_workload(args):
    os.makedirs(args.results, exist_ok=True)
    os.makedirs(args.work, exist_ok=True)
    results = os.path.join(args.results, "runs.jsonl")
    w = prepare(args.kind, args.n, args.reachable, args.work, args.jdk, args.packaging)
    meta = json.load(open(os.path.join(w.root, "workload.json")))
    log(f"workload {args.kind} n={args.n} reachable={args.reachable} packaging={args.packaging}: "
        f"{meta['class_files']} class files, javac {meta['javac_s']:.1f}s, JVM output {w.java_out!r}")
    extra = args.extra.split() if args.extra else []
    base = {"workload": args.kind, "n": args.n, "reachable": args.reachable, "packaging": args.packaging,
            "class_files": meta["class_files"], "extra": extra, "host": os.uname().nodename}
    bins = os.path.join(w.root, "bin")
    os.makedirs(bins, exist_ok=True)
    scenarios = args.scenarios.split(",")
    for rep in range(args.reps):
        log(f"rep {rep + 1}/{args.reps}")
        base_rec = dict(base, rep=rep)
        warm_cache = None
        for sc in scenarios:
            if sc == "cold" or (sc != "nocache" and warm_cache is None):
                cache = os.path.join(args.work, f"cache-{args.kind}-{args.n}-{rep}")
                shutil.rmtree(cache, ignore_errors=True)
                os.makedirs(cache)
                out = os.path.join(bins, "app")
                sb_build(args, w, w.inputs, out, cache, extra, "cold", dict(base_rec, scenario="cold"), results,
                         run_app_reps=args.app_reps, sample_temp=args.sample_temp, expect=w.java_out)
                warm_cache = cache
                if sc == "cold":
                    continue
            if sc == "nocache":
                sb_build(args, w, w.inputs, os.path.join(bins, "app-nocache"), "none", extra, "nocache",
                         dict(base_rec, scenario="nocache"), results, expect=w.java_out)
            elif sc == "nochange":
                sb_build(args, w, w.inputs, os.path.join(bins, "app"), warm_cache, extra, "nochange",
                         dict(base_rec, scenario="nochange"), results)
            elif sc == "altout":
                sb_build(args, w, w.inputs, os.path.join(bins, f"app-alt{rep}"), warm_cache, extra, "altout",
                         dict(base_rec, scenario="altout"), results, expect=w.java_out)
            elif sc.startswith("edit:"):
                edit = sc.split(":", 1)[1]
                em = prepare_edit(w, args.kind, edit, args.jdk)
                # Fresh copies of the warm cache and of the -o binary so edits do not stack.
                ecache = warm_cache + f"-{edit}"
                shutil.rmtree(ecache, ignore_errors=True)
                subprocess.run(["cp", "-c", "-R", warm_cache, ecache], check=True)
                ebin = os.path.join(bins, f"app-{edit}")
                shutil.copy2(os.path.join(bins, "app"), ebin)
                # The edited inputs must sit at the original input path for a
                # realistic rebuild (the build record and indexes key on paths).
                staged = w.inputs[0] + ".staged"
                shutil.rmtree(staged, ignore_errors=True)
                os.rename(w.inputs[0], staged)
                subprocess.run(["cp", "-c", "-R", em["dir"], w.inputs[0]], check=True)
                try:
                    rec = sb_build(args, w, w.inputs, os.path.join(bins, "app"), ecache, extra, sc,
                                   dict(base_rec, scenario=sc, changed_classes=em["changed_classes"]),
                                   results, expect=em["java_out"])
                finally:
                    shutil.rmtree(w.inputs[0])
                    os.rename(staged, w.inputs[0])
                    # Restore the baseline binary at -o for the next scenario.
                    if os.path.exists(ebin):
                        shutil.copy2(ebin, os.path.join(bins, "app"))
                        os.remove(ebin)
                shutil.rmtree(ecache, ignore_errors=True)
            elif sc == "cold":
                pass
            else:
                raise SystemExit(f"unknown scenario {sc}")
    # Leave the last cache for inspection only if asked.
    if not args.keep_caches:
        for rep in range(args.reps):
            shutil.rmtree(os.path.join(args.work, f"cache-{args.kind}-{args.n}-{rep}"), ignore_errors=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--sb", required=True)
    p.add_argument("--jdk", required=True)
    p.add_argument("--results", required=True)
    p.add_argument("--work", default="/var/tmp/sb-audit/bench-work")
    sub = p.add_subparsers(dest="cmd", required=True)
    w = sub.add_parser("workload")
    w.add_argument("kind")
    w.add_argument("--n", type=int, default=100)
    w.add_argument("--reachable", type=float, default=1.0)
    w.add_argument("--packaging", default="dir", choices=["dir", "jar"])
    w.add_argument("--reps", type=int, default=3)
    w.add_argument("--scenarios", default="cold,nochange,altout")
    w.add_argument("--extra", default="", help="extra spacebound build flags, e.g. '--dev' or '--release'")
    w.add_argument("--app-reps", type=int, default=0)
    w.add_argument("--sample-temp", action="store_true")
    w.add_argument("--keep-caches", action="store_true")
    args = p.parse_args()
    args.jdk = os.path.expanduser(args.jdk)
    if args.cmd == "workload":
        cmd_workload(args)


if __name__ == "__main__":
    main()
