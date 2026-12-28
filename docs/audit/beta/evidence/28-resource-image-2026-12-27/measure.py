"""Measure one PetClinic launch on macOS after building the native executable."""

import os
import resource
import subprocess
import sys
import time
import urllib.request

path = sys.argv[1]
with open(path + ".startup.log", "w") as log:
    start = time.monotonic()
    process = subprocess.Popen(
        [path], env=dict(os.environ, SERVER_PORT="18094"), stdout=log, stderr=log
    )
    try:
        while time.monotonic() - start < 60 and process.poll() is None:
            try:
                with urllib.request.urlopen("http://127.0.0.1:18094/", timeout=10) as response:
                    body = response.read()
                    print("home", response.status, len(body), "seconds", round(time.monotonic() - start, 3))
                break
            except OSError:
                time.sleep(0.05)
        else:
            raise RuntimeError("startup failed")
    finally:
        process.terminate()
        process.wait(timeout=30)
        print("maxrss_bytes", resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)
