#!/usr/bin/env python3
"""writes.py OUTPUT.json LABEL=COMPILER... : what each scenario writes into the cache, by artifact."""
import json, os, pathlib, shutil, sys
root = pathlib.Path(__file__).resolve().parents[3]; os.chdir(root)
output = root / sys.argv[1]; compilers = dict(a.split("=", 1) for a in sys.argv[2:])
script = root / "docs/development-evidence/backend-audit/measure.py"
sys.argv = [str(script), "timing", "/dev/null"]
scope = {"__file__": str(script)}
exec(compile(script.read_text().split("\ndef inventory():")[0], str(script), "exec"), scope)
WORK, sha, SCENARIOS = scope["WORK"], scope["sha"], scope["SCENARIOS"]
def artifact(name):
    top = name.split("/")
    if top[0] == "reachability": return "reachability/" + top[1]
    if top[0] == "builds": return "build digests" if top[1].startswith("digests") else "build record"
    if top[0] == "layout": return "layout shapes" if "shapes-" in name else "layout"
    if top[0] == "objects": return "object digests" if name.endswith(".sha256") else "cache usage" if ".usage" in name else "objects"
    return {"module-index": "module index", "links": "link stamp"}.get(top[0], top[0])
def snapshot(cache):
    found = {}
    for path in cache.rglob("*"):
        if path.is_file():
            info = path.stat(); found[str(path.relative_to(cache))] = (info.st_ino, info.st_size, info.st_mtime_ns)
    return found
report = {}
for label, compiler in compilers.items():
    scope["SB"] = compiler
    where = WORK / label; (where / "other").mkdir(parents=True); cache = where / "cache"
    digests = {}
    for name, jar, out in SCENARIOS:
        before = snapshot(cache) if cache.exists() else {}
        scope["compile_once"](jar, cache, where / out, False)
        after = snapshot(cache)
        rows = {}
        for key, value in after.items():
            old = before.get(key)
            if old == value: continue
            if old and old[0] == value[0] and old[1] == value[1] and digests.get(key) == sha(cache / key):
                continue  # only its date
            digest = sha(cache / key)
            row = rows.setdefault(artifact(key), {"written": 0, "identical": 0})
            row["written"] += value[1]
            if digests.get(key) == digest: row["identical"] += value[1]
            digests[key] = digest
        report.setdefault(label, {})[name] = {k: {a: round(b / 1e6, 3) for a, b in v.items()} for k, v in sorted(rows.items())}
    shutil.rmtree(where)
shutil.rmtree(WORK)
output.write_text(json.dumps(report, indent=1) + "\n")
for label, scenarios in report.items():
    for name, rows in scenarios.items():
        print(label, name, "| total", round(sum(r["written"] for r in rows.values()), 2), "identical", round(sum(r["identical"] for r in rows.values()), 2), "|",
              {k: v["written"] for k, v in rows.items() if v["written"] >= 0.1})
