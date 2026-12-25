# SPDX-License-Identifier: AGPL-3.0
"""Verify the disk image app preserves every file byte, mode and symlink."""
import hashlib
import os
import stat
import sys
from pathlib import Path

def manifest(root):
    root = Path(root)
    result = {}
    for base, directories, files in os.walk(root, followlinks=False):
        for name in directories + files:
            path = Path(base) / name
            key = path.relative_to(root).as_posix()
            st = path.lstat()
            if stat.S_ISLNK(st.st_mode):
                result[key] = ("link", os.readlink(path))
            elif stat.S_ISREG(st.st_mode):
                with path.open("rb") as f:
                    digest = hashlib.sha256(f.read()).hexdigest()
                result[key] = ("file", digest, stat.S_IMODE(st.st_mode))
            elif stat.S_ISDIR(st.st_mode):
                result[key] = ("dir",)
            else:
                raise RuntimeError(f"Unexpected special file: {key}")
    return result

original, disk_image = map(manifest, sys.argv[1:3])
if original != disk_image:
    differing = sorted(k for k in original.keys() | disk_image.keys()
                      if original.get(k) != disk_image.get(k))
    raise RuntimeError(f"App payload differs at {differing[:25]}")
print(f"Verified identical app payload: {len(original)} entries (file bytes, modes, links).")
