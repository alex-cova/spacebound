#!/usr/bin/env python3
"""Give every tracked file a modification time that depends only on its content.

SwiftPM rebuilds what changed in size or modification time. A fresh checkout
gives every file a new time, so CI's restored .build would be of no use.
"""
import os
import subprocess

# In a CI container the checkout belongs to another user.
listing = subprocess.run(["git", "-c", "safe.directory=*", "ls-files", "-s", "-z"],
                         capture_output=True, check=True).stdout
for entry in filter(None, listing.split(b"\0")):
    meta, path = entry.split(b"\t", 1)
    mode, blob = meta.split()[:2]
    if mode != b"160000":  # not a submodule
        # Between 2000 and 2009, so never newer than a build.
        stamp = 946_684_800 + int(blob[:7], 16)
        os.utime(path, (stamp, stamp), follow_symlinks=False)
