#!/usr/bin/env python3
"""Merge the module's include files into one config.dae.

Doona reads/writes the main config file, so the packaged module must not rely
on config.d/*.dae. The package deliberately contains no nodes; the optional
--nodes file is only used when migrating a working device.
"""

from __future__ import annotations

import argparse
import pathlib
import re


def strip_comment(line: str) -> str:
    out: list[str] = []
    quote: str | None = None
    escaped = False
    for char in line:
        if escaped:
            out.append(char)
            escaped = False
        elif quote is not None and char == "\\":
            out.append(char)
            escaped = True
        elif quote is not None:
            out.append(char)
            if char == quote:
                quote = None
        elif char in ("'", '"'):
            quote = char
            out.append(char)
        elif char == "#":
            break
        else:
            out.append(char)
    return "".join(out)


def blocks(text: str) -> tuple[list[str], list[tuple[str, list[str]]]]:
    header: list[str] = []
    result: list[tuple[str, list[str]]] = []
    depth = 0
    name = None
    body: list[str] = []
    for line in text.splitlines():
        code = strip_comment(line)
        if depth == 0:
            match = re.match(r"^\s*([A-Za-z_][A-Za-z0-9_-]*)\s*\{", code)
            if match:
                name = match.group(1)
                body = [line]
                depth = code.count("{") - code.count("}")
                if depth == 0:
                    result.append((name, body))
                    name = None
                continue
            header.append(line)
            continue
        body.append(line)
        depth += code.count("{") - code.count("}")
        if depth == 0:
            result.append((name, body))
            name = None
    if depth:
        raise SystemExit("unbalanced braces")
    return header, result


def pick(path: pathlib.Path, names: set[str]) -> list[tuple[str, list[str]]]:
    if not path.is_file():
        return []
    _, found = blocks(path.read_text(encoding="utf-8"))
    return [(name, body) for name, body in found if name in names]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--main", required=True, type=pathlib.Path)
    parser.add_argument("--parts", required=True, type=pathlib.Path)
    parser.add_argument("--nodes", type=pathlib.Path)
    parser.add_argument("--out", required=True, type=pathlib.Path)
    args = parser.parse_args()

    header, main_blocks = blocks(args.main.read_text(encoding="utf-8"))
    replaced = {
        "include",
        "experimental",
        "dns",
        "assets",
        "routing",
        "node",
        "group",
        "subscription",
    }
    kept = [(name, body) for name, body in main_blocks if name not in replaced]

    merged: list[tuple[str, list[str]]] = []
    merged.extend(kept)
    merged.extend(pick(args.parts / "api.dae", {"experimental"}))
    merged.extend(pick(args.parts / "dns.dae", {"dns"}))
    merged.extend(pick(args.parts / "geodata.dae", {"assets"}))
    merged.extend(pick(args.parts / "route.dae", {"routing"}))

    if args.nodes:
        node_blocks = pick(args.nodes, {"node", "subscription", "group"})
        if not node_blocks:
            raise SystemExit("no node/subscription/group block in --nodes")
        merged.extend(node_blocks)
    else:
        merged.append(("node", ["# Add nodes here; doona reads and writes this file.", "node {", "}"]))
        merged.append(("group", ["group {", "    proxy {", "    }", "}"]))

    lines: list[str] = [
        "# honk4magisk configuration. Doona reads and writes this single file.",
        "#",
        "# WAN-only: intercept every TCP/UDP flow originated by the phone.",
        "# No config.d/ include is used.",
        "",
    ]
    for _, body in merged:
        lines.extend(body)
        lines.append("")
    args.out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"merged blocks: {[name for name, _ in merged]}")
    print(f"wrote {args.out} ({args.out.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
