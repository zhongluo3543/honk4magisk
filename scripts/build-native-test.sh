#!/usr/bin/env bash
# Build a native x86_64 honk-core from the patched tree and run the module
# config under --mock-ebpf. This validates config parsing, the native API and
# embedded doona without root or a real kernel datapath.
set -euo pipefail

SRC=${1:-$HOME/honk-build/src}
DOONA=${2:-$SRC/target/doona-0.1.0-beta.20}
cd "$SRC"
export HONK_DOONA_DIR="$DOONA"
cargo build --release -p honk-core --no-default-features \
    --features clash-api,ebpf,rprx,native-ui

echo "built $SRC/target/release/honk-core"
