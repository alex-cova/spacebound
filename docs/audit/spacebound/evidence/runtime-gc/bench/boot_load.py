#!/usr/bin/env python3
"""Start a native Spring Boot program, time its first response, send it
N requests to /greeting, stop it, and report the collections it made and its
peak RSS (from wait4).

Usage: boot_load.py <binary> [requests] [port]
SPACEBOUND_GC_PERCENT in the environment reaches the program.
"""
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
import urllib.request

binary = sys.argv[1]
requests = int(sys.argv[2]) if len(sys.argv) > 2 else 5000
port = int(sys.argv[3]) if len(sys.argv) > 3 else 28532
env = dict(os.environ, SERVER_PORT=str(port), SPACEBOUND_GC_LOG="1")
url = f"http://127.0.0.1:{port}/greeting?name="
try:
    urllib.request.urlopen(url + "probe", timeout=1)
    sys.exit(f"something already answers on port {port}")
except OSError:
    pass
log = tempfile.TemporaryFile(mode="w+")
start = time.perf_counter()
p = subprocess.Popen([binary], env=env, stdout=subprocess.DEVNULL, stderr=log)
first = None
for _ in range(600):
    try:
        with urllib.request.urlopen(url + "Ada", timeout=2) as r:
            r.read()
        first = time.perf_counter() - start
        break
    except OSError:
        if p.poll() is not None:
            break
        time.sleep(0.05)
load = 0.0
if first is not None:
    t = time.perf_counter()
    for i in range(requests):
        with urllib.request.urlopen(url + f"Ada{i}", timeout=5) as r:
            r.read()
    load = time.perf_counter() - t
    p.send_signal(signal.SIGTERM)
if p.returncode is not None:
    log.seek(0)
    sys.exit(f"exited with {p.returncode} before it answered; stderr: {log.read()[-1500:]}")
# Reap it here, not through Popen, to get its resource usage.
usage = None
deadline = time.monotonic() + 20
while usage is None:
    pid, _, rusage = os.wait4(p.pid, os.WNOHANG)
    if pid:
        usage = rusage
    elif time.monotonic() > deadline:
        p.kill()
        usage = os.wait4(p.pid, 0)[2]
    else:
        time.sleep(0.05)
p.returncode = 0
log.seek(0)
err = log.read()
if first is None:
    sys.exit(f"no response; stderr: {err[-1500:]}")
young = [float(x) for x in re.findall(r": young, .*?([0-9.]+) ms", err)]
full = [float(x) for x in re.findall(r": full, .*?([0-9.]+) ms", err)]
rss = f"{usage.ru_maxrss / 2**20:.0f} MiB"
print(f"first_response {first:.2f} s  {requests} requests {load:.2f} s ({load / requests * 1e3:.2f} ms each)"
      f"  young {len(young)} full {len(full)} gc {(sum(young) + sum(full)) / 1e3:.2f} s  peak rss {rss}")
