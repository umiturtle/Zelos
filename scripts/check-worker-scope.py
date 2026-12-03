#!/usr/bin/env python3
"""Verify that a staged worker patch changes only regular files in its assigned scope."""
import os
import re
import subprocess
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: check-worker-scope.py <allowed-directory>", file=sys.stderr)
        return 2
    allowed = sys.argv[1].rstrip("/")
    if not re.fullmatch(r"(?:src|docs/tasks)(?:/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*", allowed):
        print("Allowed directory must be src, docs/tasks, or one of their subdirectories", file=sys.stderr)
        return 2
    raw = subprocess.check_output(["git", "diff", "--cached", "--raw", "--no-renames", "-z"])
    if not raw:
        print("No worker changes found", file=sys.stderr)
        return 1
    entries = raw.rstrip(b"\0").split(b"\0")
    for header, encoded_path in zip(entries[::2], entries[1::2], strict=True):
        path = os.fsdecode(encoded_path)
        if not path.startswith((allowed + "/", "docs/tasks/")):
            print(f"Path guard violation: {path!r}", file=sys.stderr)
            return 1
        # Reject symlinks and gitlinks. Deletions have new mode 000000.
        if header.split()[1] not in (b"000000", b"100644", b"100755"):
            print(f"Worker patch must change regular files only: {path!r}", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
