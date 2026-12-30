#!/usr/bin/env python3
"""Start a command, send it signals, and report how and when it ended.

    signals.py [--wait-for FILE] --at SECONDS:SIGNAL ... -- command...

--wait-for starts the clock when FILE appears, so that a signal can be aimed
at a stage (a wrapper touches the file when that stage starts). The command is
started from here, not as a background job of a shell, which would ignore
SIGINT.
"""
import argparse
import os
import signal
import subprocess
import sys
import time

parser = argparse.ArgumentParser()
parser.add_argument("--wait-for")
parser.add_argument("--at", action="append", required=True)
parser.add_argument("command", nargs=argparse.REMAINDER)
args = parser.parse_args()
command = args.command[1:] if args.command[:1] == ["--"] else args.command

child = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
if args.wait_for:
    deadline = time.time() + 120
    while not os.path.exists(args.wait_for) and child.poll() is None and time.time() < deadline:
        time.sleep(0.05)
start = time.time()
for spec in args.at:
    seconds, name = spec.split(":")
    time.sleep(max(0.0, start + float(seconds) - time.time()))
    if child.poll() is None:
        child.send_signal(getattr(signal, name))
        print("sent %s after %s s" % (name, seconds))
try:
    out, err = child.communicate(timeout=300)
except subprocess.TimeoutExpired:
    child.kill()
    out, err = child.communicate()
    print("killed after 300 s")
code = child.returncode
print("status %d, ended %.1f s after the clock started" % (code if code >= 0 else 128 - code, time.time() - start))
for line in (out + err).splitlines()[:4]:
    print("  " + line[:200])
