#!/usr/bin/env python3
"""Materialize the module config for a local --mock-ebpf smoke test."""

from __future__ import annotations

import argparse
import pathlib
import shutil


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", type=pathlib.Path, required=True)
    parser.add_argument("--out", type=pathlib.Path, required=True)
    parser.add_argument("--port", default="19527")
    parser.add_argument("--wan", default="")
    args = parser.parse_args()

    config = (args.repo / "module" / "config" / "config.dae").read_text(encoding="utf-8")
    config = config.replace("data_dir: '/data/adb/honk'", f"data_dir: '{args.out}'")
    config = config.replace("log_file: 'run/honk.log'", "log_file: 'honk.log'")
    config = config.replace("listen: '127.0.0.1:9527'", f"listen: '127.0.0.1:{args.port}'")
    if args.wan:
        config = config.replace("wan_interface: auto", f"wan_interface: {args.wan}")

    if args.out.exists():
        shutil.rmtree(args.out)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "config.dae").write_text(config, encoding="utf-8")
    print(args.out / "config.dae")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
