#!/usr/bin/env python3
"""Run a command under a time limit and a memory limit, and report the peaks.

    watchdog.py [--seconds S] [--mb M] [--threads] -- command...

The command gets its own process group, which is killed at a limit. Memory is
the physical footprint of the command's first process (macOS proc_pid_rusage).
One summary line goes to standard error. The status is the command's, or 128+N
when a signal N ended it.
"""
import argparse
import ctypes
import os
import signal
import subprocess
import sys
import time


class Usage(ctypes.Structure):  # struct rusage_info_v0
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(n, ctypes.c_uint64) for n in (
        "user", "system", "idle_wakeups", "interrupt_wakeups", "pageins", "wired",
        "resident", "footprint", "start", "exit")]


libproc = ctypes.CDLL("/usr/lib/libproc.dylib")


def footprint_mb(pid):
    usage = Usage()
    if libproc.proc_pid_rusage(pid, 0, ctypes.byref(usage)) != 0:
        return 0.0
    return usage.footprint / 1048576


def threads(pid):
    out = subprocess.run(["ps", "-M", "-p", str(pid)], capture_output=True, text=True).stdout
    return max(0, len(out.splitlines()) - 1)


parser = argparse.ArgumentParser()
parser.add_argument("--seconds", type=float, default=60)
parser.add_argument("--mb", type=float, default=2048)
parser.add_argument("--threads", action="store_true")
parser.add_argument("command", nargs=argparse.REMAINDER)
args = parser.parse_args()
command = args.command[1:] if args.command[:1] == ["--"] else args.command

started = time.time()
child = subprocess.Popen(command, start_new_session=True)
peak_mb, peak_threads, reason = 0.0, 0, None
while child.poll() is None:
    mb = footprint_mb(child.pid)
    peak_mb = max(peak_mb, mb)
    if args.threads:
        peak_threads = max(peak_threads, threads(child.pid))
    if mb > args.mb:
        reason = "over %d MB" % args.mb
    elif time.time() - started > args.seconds:
        reason = "still running after %d s" % args.seconds
    if reason:
        os.killpg(child.pid, signal.SIGKILL)
        child.wait()
        break
    time.sleep(0.05)

status = child.returncode
line = "watchdog: status %d, %.1f s, peak %d MB" % (status, time.time() - started, peak_mb)
if args.threads:
    line += ", peak %d threads" % peak_threads
if reason:
    line += ", KILLED: " + reason
if status < 0:
    line += " (signal %s)" % signal.Signals(-status).name
    status = 128 - status
print(line, file=sys.stderr, flush=True)
sys.exit(status)
