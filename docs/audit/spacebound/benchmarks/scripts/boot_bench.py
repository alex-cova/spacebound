#!/usr/bin/env python3
"""Spring Boot fixture (fixtures/boot at c728d850) build scenarios.

  boot_bench.py --sb SB --jdk JDK --jar beta.jar --edited-jar beta-edited.jar --work DIR --results runs.jsonl
                [--flags "--dev"] [--label default] [--http]

Scenarios, in order, sharing one fresh cache: cold, nochange, altout, edit
(the edited jar staged at the original input path), revert. Build flags follow
scripts/check-boot.sh: --missing-classes=runtime --reflection=app plus an app
directory holding spring.properties (spring.aot.enabled=true). With --http the
cold and edit binaries are started and GET /greeting?name=Ada is checked.
"""
import argparse
import json
import os
import shutil
import signal
import subprocess
import time
import urllib.request


def run(cmd, env, out_prefix):
    t0 = time.perf_counter()
    load = os.getloadavg()
    with open(out_prefix + ".stdout", "wb") as o, open(out_prefix + ".stderr", "wb") as e:
        p = subprocess.Popen(cmd, env=env, stdout=o, stderr=e)
        _, status, ru = os.wait4(p.pid, 0)
    return {"wall_s": time.perf_counter() - t0, "user_s": ru.ru_utime, "sys_s": ru.ru_stime,
            "cpu_s": ru.ru_utime + ru.ru_stime, "tree_max_rss_bytes": ru.ru_maxrss,
            "exit": os.waitstatus_to_exitcode(status), "loadavg_before": load}


def http_check(binary, port, expect):
    env = dict(os.environ, SERVER_PORT=str(port))
    p = subprocess.Popen([binary], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    t0 = time.perf_counter()
    body, started = None, None
    try:
        for _ in range(300):
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{port}/greeting?name=Ada", timeout=2) as r:
                    body = r.read().decode()
                    started = time.perf_counter() - t0
                    break
            except Exception:
                if p.poll() is not None:
                    break
                time.sleep(0.05)
    finally:
        p.send_signal(signal.SIGTERM)
        try:
            p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            p.kill()
    return {"body": body, "first_response_s": started, "ok": body is not None and expect in body}


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--sb", required=True)
    a.add_argument("--jdk", required=True)
    a.add_argument("--jar", required=True)
    a.add_argument("--edited-jar", required=True)
    a.add_argument("--work", required=True)
    a.add_argument("--results", required=True)
    a.add_argument("--flags", default="")
    a.add_argument("--label", default="default")
    a.add_argument("--http", action="store_true")
    a.add_argument("--port", type=int, default=28531)
    a.add_argument("--scenarios", default="cold,nochange,altout,edit,revert")
    args = a.parse_args()
    w = os.path.join(args.work, args.label)
    shutil.rmtree(w, ignore_errors=True)
    os.makedirs(os.path.join(w, "app"))
    open(os.path.join(w, "app", "spring.properties"), "w").write("spring.aot.enabled=true\n")
    jar = os.path.join(w, "beta.jar")
    shutil.copy2(args.jar, jar)
    cache = os.path.join(w, "cache")
    env = dict(os.environ, JAVA_HOME=args.jdk, PATH=f"{args.jdk}/bin:" + os.environ["PATH"], TMPDIR=os.path.join(w, "tmp") + "/")
    os.makedirs(env["TMPDIR"])
    flags = args.flags.split()
    for sc in args.scenarios.split(","):
        out = os.path.join(w, "beta" if sc != "altout" else "beta-alt")
        if sc == "edit":
            shutil.copy2(args.edited_jar, jar)
        if sc == "revert":
            shutil.copy2(args.jar, jar)
        stats = out + f".{sc}.stats.json"
        cmd = [args.sb, "build", "--jdk", args.jdk, "--cache-dir", cache, "--missing-classes=runtime",
               "--reflection=app", "--stats-json", stats, "-o", out] + flags + [os.path.join(w, "app"), jar]
        rec = {"workload": "boot", "label": args.label, "scenario": sc, "flags": flags, "cmd": " ".join(cmd),
               "jdk": args.jdk}
        rec.update(run(cmd, env, out + f".{sc}"))
        if os.path.exists(stats):
            st = json.load(open(stats))
            rec["seconds"] = st.get("seconds")
            rec["stats"] = {k: st.get(k) for k in ["classes", "classes_loaded", "methods_reachable", "modules_regenerated",
                                                   "modules_reused", "objects_compiled", "ir_bytes_generated",
                                                   "clang_processes", "peak_rss_bytes", "output_bytes",
                                                   "module_miss_reasons", "reachability_outer_passes",
                                                   "reachability_summary_hits", "reachability_summary_misses",
                                                   "diagnostics", "resources_bytes", "up_to_date"]}
            rec["stats"]["jdk_classes_compiled"] = len(st.get("jdk_classes_compiled") or [])
        if rec["exit"] != 0:
            rec["stderr_tail"] = open(out + f".{sc}.stderr", errors="replace").read()[-2000:]
        elif os.path.exists(out):
            rec["binary_bytes"] = os.path.getsize(out)
            if args.http and sc in ("cold", "edit"):
                rec["http"] = http_check(out, args.port, "edited:Hi, Ada" if sc == "edit" else "Hi, Ada")
        open(args.results, "a").write(json.dumps(rec) + "\n")
        s = rec.get("seconds") or {}
        print(f"{args.label} {sc}: exit {rec['exit']} wall {rec['wall_s']:.2f}s cpu {rec['cpu_s']:.1f}s "
              f"rss {rec['tree_max_rss_bytes'] / 1e6:.0f}MB phases "
              + " ".join(f"{k}={v:.2f}" for k, v in s.items() if v and v > 0.1)
              + (f" http={rec['http']}" if "http" in rec else ""), flush=True)


if __name__ == "__main__":
    main()
