#!/usr/bin/env bash
# Build the patched honk-core and (optionally) the module zip on Linux/WSL.
#
#   ./scripts/build-wsl.sh /mnt/d/code/honk4magisk
#
# Requires: rustup with the pinned stable + nightly, bpf-linker, zig 0.14.1,
# cmake, clang/libclang, libbpf headers, git and network access.
set -euo pipefail

REPO=${1:-$(cd "$(dirname "$0")/.." && pwd)}
WORK=${HONK_WORK:-$HOME/honk-build}
TAG=${HONK_TAG:-debug.2026.10.15.native-api.1}
TARGET=${HONK_TARGET:-aarch64-unknown-linux-musl}
SRC="$WORK/src"
DOONA_DIR="$WORK/src/target/doona-0.1.0-beta.20"

mkdir -p "$WORK"
if [ ! -d "$SRC/crates/honk-core" ]; then
    echo "==> fetching $TAG"
    rm -rf "$SRC"
    mkdir -p "$SRC"
    curl -fsSL --retry 3 -o "$WORK/honk.tar.gz" \
        "https://github.com/Glassyiris/honk/archive/refs/tags/${TAG}.tar.gz"
    tar -xzf "$WORK/honk.tar.gz" -C "$SRC" --strip-components=1
fi

echo "==> applying Android/6.6 patches"
python3 "$REPO/scripts/patch-honk.py" --src "$SRC"
python3 "$REPO/scripts/patch-ebpf-stack.py" --src "$SRC"

echo "==> building eBPF object"
(
    cd "$SRC/crates/honk-ebpf"
    cargo build --release -Zbuild-std=core --target bpfel-unknown-none
)
readelf -S "$SRC/crates/honk-ebpf/target/bpfel-unknown-none/release/honk-ebpf" \
    | grep -q '\.BTF'

if [ ! -d "$DOONA_DIR" ]; then
    echo "==> fetching doona"
    (cd "$SRC" && ./ci/fetch-doona.sh)
fi

mkdir -p "$REPO/module/doona"
cp -r "$DOONA_DIR"/LICENSE "$DOONA_DIR"/LICENSES "$DOONA_DIR"/NOTICE \
    "$DOONA_DIR"/THIRD-PARTY-NOTICES.txt "$REPO/module/doona/" 2>/dev/null || true

echo "==> building $TARGET"
cd "$SRC"
export HONK_DOONA_DIR="$DOONA_DIR"
export ZIGCC_TARGET="${TARGET/-unknown/}"
L=$(printf '%s' "$TARGET" | tr '-' '_')
U=$(printf '%s' "$TARGET" | tr 'a-z-' 'A-Z_')
export "CC_${L}=$PWD/ci/zigcc"
export "CXX_${L}=$PWD/ci/zigcxx"
export "CARGO_TARGET_${U}_LINKER=$PWD/ci/zigcc"
export "CARGO_TARGET_${U}_RUSTFLAGS=-C link-self-contained=no"
export BINDGEN_EXTRA_CLANG_ARGS="$(./ci/zig-bindgen-env "$ZIGCC_TARGET")"

cargo build --release -p honk-core --no-default-features \
    --features clash-api,ebpf,rprx,native-ui --target "$TARGET"

mkdir -p "$REPO/module/bin"
cp "target/${TARGET}/release/honk-core" "$REPO/module/bin/honk-core"
chmod 0755 "$REPO/module/bin/honk-core"
file "$REPO/module/bin/honk-core" || true

echo "==> packaging module"
python3 "$REPO/scripts/package.py" --binary "$REPO/module/bin/honk-core" --require-binary
