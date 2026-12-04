#!/usr/bin/env python3
"""Assemble the Magisk/KernelSU module zip.

Usage:
  python scripts/package.py --binary module/bin/honk-core
  python scripts/package.py                 # source-only, no binary

The zip stores Unix modes so Android's unzip keeps scripts executable.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import shutil
import sys
import time
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
MODULE = ROOT / "module"
VERSION = "0.0.0"
SOURCE_TAG = os.environ.get("HONK_SOURCE_TAG", "Glassyiris/honk@debug.2026.10.15.native-api.1 (Android patched, aarch64-unknown-linux-musl)")


def module_version() -> str:
    prop = MODULE / "module.prop"
    if prop.is_file():
        for line in prop.read_text(encoding="utf-8").splitlines():
            if line.startswith("version="):
                return line.split("=", 1)[1].strip()
    return VERSION


def sha256(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def copy_tree(source: pathlib.Path, target: pathlib.Path) -> None:
    for path in source.rglob("*"):
        relative = path.relative_to(source)
        if any(part in {".git", "__pycache__"} for part in relative.parts):
            continue
        destination = target / relative
        if path.is_dir():
            destination.mkdir(parents=True, exist_ok=True)
        elif path.is_file():
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, destination)


def executable(relative: pathlib.PurePosixPath) -> bool:
    if relative.name.endswith((".sh", ".py")):
        return True
    return relative.name in {"honk-core", "honk-ctl"}


def add_file(archive: zipfile.ZipFile, path: pathlib.Path, arcname: str) -> None:
    info = zipfile.ZipInfo.from_file(path, arcname)
    info.create_system = 3
    info.compress_type = zipfile.ZIP_DEFLATED
    posix = pathlib.PurePosixPath(arcname)
    mode = 0o100755 if executable(posix) else 0o100644
    info.external_attr = (mode << 16)
    with path.open("rb") as handle:
        archive.writestr(info, handle.read())


def add_dir(archive: zipfile.ZipFile, arcname: str) -> None:
    info = zipfile.ZipInfo(arcname.rstrip("/") + "/")
    info.create_system = 3
    info.external_attr = (0o40755 << 16) | 0x10
    archive.writestr(info, b"")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", type=pathlib.Path)
    parser.add_argument("--out", type=pathlib.Path, default=ROOT / "dist")
    parser.add_argument("--require-binary", action="store_true")
    args = parser.parse_args()

    binary = args.binary
    if binary is None and (MODULE / "bin" / "honk-core").is_file():
        binary = MODULE / "bin" / "honk-core"
    if args.require_binary and (binary is None or not binary.is_file()):
        print("no honk-core binary supplied", file=sys.stderr)
        return 1

    version = module_version()
    stage = ROOT / "build" / "module"
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)

    copy_tree(MODULE, stage)
    # KernelSU reads webroot/; some MMRL builds look for webui/. Ship both.
    if (stage / "webroot").is_dir() and not (stage / "webui").is_dir():
        copy_tree(stage / "webroot", stage / "webui")
    (stage / "bin").mkdir(exist_ok=True)
    (stage / "bin" / ".gitkeep").write_text("", encoding="utf-8")
    if binary is not None:
        shutil.copy2(binary, stage / "bin" / "honk-core")

    for name in (
        "README.md",
        "README.zh.md",
        "LICENSE",
        "THIRD-PARTY-NOTICES.md",
        "SOURCE.md",
    ):
        source = ROOT / name
        if source.is_file():
            shutil.copy2(source, stage / name)
    if (ROOT / "docs").is_dir():
        copy_tree(ROOT / "docs", stage / "docs")

    if not (stage / "bin" / "honk-core").is_file():
        (stage / "bin" / "README.txt").write_text(
            "honk-core was not bundled in this zip.\n"
            "Download the patched aarch64 build and place it at\n"
            "/data/adb/honk/bin/honk-core, or set HONK_BIN_URL in\n"
            "/data/adb/honk/honk.conf and run honk-ctl fetch-binary.\n",
            encoding="utf-8",
        )

    info = {
        "module": "honk4magisk",
        "version": version,
        "built_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "honk_source": SOURCE_TAG,
        "patches": "V1Eerie Android compatibility patch set: cgroup capture skip, 6.6 verifier stack and Android socket-mark fixes; runtime cellular-only policy",
        "binary_sha256": sha256(binary) if binary and binary.is_file() else None,
    }
    (stage / "build-info.json").write_text(json.dumps(info, indent=2) + "\n", encoding="utf-8")

    args.out.mkdir(parents=True, exist_ok=True)
    zip_path = args.out / f"honk4magisk-{version}.zip"
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(stage.rglob("*")):
            if path.is_dir():
                continue
            relative = path.relative_to(stage).as_posix()
            add_file(archive, path, relative)

    print(f"{zip_path} ({zip_path.stat().st_size} bytes, sha256={sha256(zip_path)})")
    if not (stage / "bin" / "honk-core").is_file():
        print("WARNING: source-only zip (no honk-core binary)", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
