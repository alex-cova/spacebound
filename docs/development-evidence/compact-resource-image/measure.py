#!/usr/bin/env python3
"""Measure compatible and compact resource modes on one fixture.

Usage:
  JAVA_HOME=/path/to/jdk-27 python3 measure.py FIXTURE.jar OUTDIR [extra spacebound args...]

Both builds use the same compiler, fixture, profile, cache root, and options,
changing only --resource-mode. The script records exact executable sizes and
the resource accounting from --stats-json. It does not run the executables.
"""
import json
import os
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
COMPILER = pathlib.Path(os.environ.get("SPACEBOUND", ROOT / ".build/release/spacebound"))


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    fixture = pathlib.Path(sys.argv[1]).resolve()
    out = pathlib.Path(sys.argv[2]).resolve()
    extra = sys.argv[3:]
    out.mkdir(parents=True, exist_ok=True)
    results = {}
    for mode in ("compatible", "compact"):
        binary = out / f"app-{mode}"
        stats_file = out / f"{mode}.json"
        cache = out / f"cache-{mode}"
        cmd = [
            str(COMPILER), "build", "--release", "--spring-aot=enabled",
            "--reflection=app", "--missing-classes=runtime",
            "--resource-mode", mode, "--cache-dir", str(cache),
            "--stats-json", str(stats_file), "-o", str(binary),
        ] + extra + [str(fixture)]
        print("+ " + " ".join(cmd), flush=True)
        subprocess.run(cmd, check=True)
        stats = json.loads(stats_file.read_text())
        results[mode] = {
            "binary": str(binary),
            "executable_bytes": binary.stat().st_size,
            "resources_bytes": stats.get("resources_bytes"),
            "resources": stats.get("resources"),
            "peak_rss_bytes": stats.get("peak_rss_bytes"),
            "seconds_total": stats.get("seconds", {}).get("total"),
            "seconds_resources_and_launcher": stats.get("seconds", {}).get("resources_and_launcher"),
        }
    results["difference"] = {
        "executable_bytes": results["compatible"]["executable_bytes"]
        - results["compact"]["executable_bytes"],
    }
    path = out / "results.json"
    path.write_text(json.dumps(results, indent=2, sort_keys=True) + "\n")
    print(json.dumps(results["difference"], indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
