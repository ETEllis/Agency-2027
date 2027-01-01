#!/usr/bin/env bash
# Read Unicode code points directly, including matches across hexdump rows
# and files with whitespace in their names. Never follow symlinks.
set -euo pipefail
exec python3 -c '
from pathlib import Path
import os
import sys

hidden = {0xfeff, *range(0x200b, 0x2010), *range(0x202a, 0x202f), *range(0x2066, 0x206a)}
failed = set()
for root, dirs, files in os.walk("."):
    dirs[:] = [d for d in dirs if d not in (".git", "node_modules")]
    for name in files:
        if not name.endswith(".go"):
            continue
        path = Path(root) / name
        if path.is_symlink():
            continue
        with path.open(encoding="utf-8") as f:
            for line, text in enumerate(f, 1):
                hits = {ord(ch) for ch in text} & hidden
                if hits:
                    failed.add(path)
                    points = ", ".join(f"U+{n:04X}" for n in sorted(hits))
                    print(f"{path} line {line} contains {points}", file=sys.stderr)
if failed:
    sys.exit(f"Hidden characters found in {len(failed)} Go files.")
print("No hidden characters found in any Go files.")
'
