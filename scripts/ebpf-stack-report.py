#!/usr/bin/env python3
"""Report per-function BPF stack usage from llvm-objdump output.

The 6.6 verifier rounds each subprogram's stack depth up to 32 bytes, while
6.12 rounds a JIT program to 16 bytes. A 544-byte combined depth on 6.6 can
therefore be exactly 512 on 6.12. This report helps find the frames to shrink.
"""

from __future__ import annotations

import re
import subprocess
import sys

FUNC = re.compile(r"^[0-9a-f]+ <([^>]+)>:$")
STACK = re.compile(r"r10 - (0x[0-9a-fA-F]+|\d+)")


def main() -> int:
    obj = sys.argv[1] if len(sys.argv) > 1 else "honk-ebpf"
    output = subprocess.run(
        ["llvm-objdump", "-d", "--no-show-raw-insn", obj],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    current = None
    depths: dict[str, int] = {}
    for line in output.splitlines():
        match = FUNC.match(line.strip())
        if match:
            current = match.group(1)
            depths.setdefault(current, 0)
            continue
        if current is None:
            continue
        for value in STACK.findall(line):
            offset = int(value, 0)
            depths[current] = max(depths[current], offset)
    for name, depth in sorted(depths.items(), key=lambda item: item[1], reverse=True):
        if depth:
            print(f"{depth:6d}  {name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
