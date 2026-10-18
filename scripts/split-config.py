#!/usr/bin/env python3
"""Split a working honk config.dae into main/node/api include files.

Keeps the packaged module's config.d/node.dae and config.d/api.dae populated
instead of shipping comment-only templates. Handles # comments inside quoted
node URLs and nested group/subscription blocks.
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
            continue
        if quote is not None and char == "\\":
            out.append(char)
            escaped = True
            continue
        if quote is not None:
            out.append(char)
            if char == quote:
                quote = None
            continue
        if char in ("'", '"'):
            quote = char
            out.append(char)
            continue
        if char == "#":
            break
        out.append(char)
    return "".join(out)


def split_blocks(text: str) -> tuple[list[str], list[tuple[str, list[str]]]]:
    header: list[str] = []
    blocks: list[tuple[str, list[str]]] = []
    depth = 0
    name: str | None = None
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
                    blocks.append((name, body))
                    name = None
                continue
            header.append(line)
            continue

        body.append(line)
        depth += code.count("{") - code.count("}")
        if depth == 0:
            if name is None:
                raise SystemExit("internal parser error: block name lost")
            blocks.append((name, body))
            name = None

    if depth != 0:
        raise SystemExit("unbalanced braces in config.dae")
    return header, blocks


def comments_only(path: pathlib.Path) -> list[str]:
    if not path.is_file():
        return []
    return [line for line in path.read_text(encoding="utf-8").splitlines() if line.lstrip().startswith("#") or not line.strip()]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", required=True, type=pathlib.Path)
    parser.add_argument("--config-dir", required=True, type=pathlib.Path)
    args = parser.parse_args()

    text = args.config.read_text(encoding="utf-8")
    header, blocks = split_blocks(text)

    node_names = {"node", "subscription", "group"}
    main_blocks = [(name, body) for name, body in blocks if name not in node_names and name != "experimental"]
    node_blocks = [(name, body) for name, body in blocks if name in node_names]
    api_blocks = [(name, body) for name, body in blocks if name == "experimental"]

    if not node_blocks:
        raise SystemExit("no node/subscription/group block found")
    if not api_blocks:
        raise SystemExit("no experimental/native_api block found")

    main_path = args.config_dir.parent / "config.dae"
    main_path.write_text(
        "\n".join(header + [line for _, body in main_blocks for line in body]) + "\n",
        encoding="utf-8",
    )

    node_path = args.config_dir / "node.dae"
    node_text = comments_only(node_path)
    for _, body in node_blocks:
        node_text.extend(body)
        node_text.append("")
    node_path.write_text("\n".join(node_text) + "\n", encoding="utf-8")

    api_path = args.config_dir / "api.dae"
    api_text = comments_only(api_path)
    for _, body in api_blocks:
        api_text.extend(body)
        api_text.append("")
    api_path.write_text("\n".join(api_text) + "\n", encoding="utf-8")

    print(f"main blocks: {[name for name, _ in main_blocks]}")
    print(f"node blocks: {[name for name, _ in node_blocks]}")
    print(f"api blocks: {[name for name, _ in api_blocks]}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
