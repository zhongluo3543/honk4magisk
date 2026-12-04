#!/usr/bin/env bash
# Build the current upstream Honk source using its own Alpine 3.24 musl builder.
#
# This script builds for the host architecture only. For the phone's ARM64
# module, use GitHub Actions (ubuntu-24.04-arm) or run this on native ARM64.
#
# Requires: Docker or Podman, Rust stable/nightly from upstream toolchain files,
# bpf-linker 0.11.0, curl, git, binutils and Python 3.
set -euo pipefail

REPO=${1:-$(cd "$(dirname "$0")/.." && pwd)}
WORK=${HONK_WORK:-$HOME/honk-build}
REF=${HONK_REF:-40b1fad4c1d9b70487c99e23ad32b7216f59d62e}
SRC="$WORK/honk"

mkdir -p "$WORK"
if [ ! -f "$SRC/Cargo.toml" ] || [ "$(cat "$SRC/.honk-ref" 2>/dev/null || true)" != "$REF" ]; then
    echo "==> fetching daeuniverse/honk@$REF"
    rm -rf "$SRC"
    mkdir -p "$SRC"
    curl -fsSL --retry 3 -o "$WORK/honk.tar.gz" \
        "https://github.com/daeuniverse/honk/archive/$REF.tar.gz"
    tar -xzf "$WORK/honk.tar.gz" -C "$SRC" --strip-components=1
    printf '%s' "$REF" > "$SRC/.honk-ref"
fi

case "$(uname -m)" in
    x86_64) TARGET=x86_64-unknown-linux-musl ;;
    aarch64|arm64) TARGET=aarch64-unknown-linux-musl ;;
    *) echo "Unsupported host architecture: $(uname -m)" >&2; exit 2 ;;
esac
if [ -n "${HONK_TARGET:-}" ] && [ "$HONK_TARGET" != "$TARGET" ]; then
    echo "Upstream ci/build-musl.sh is native-architecture only: host target is $TARGET, requested $HONK_TARGET." >&2
    echo "For an ARM64 phone package, use GitHub Actions on ubuntu-24.04-arm or run this script on native ARM64." >&2
    exit 2
fi

echo "==> building upstream eBPF object"
(
    cd "$SRC/crates/honk-ebpf"
    cargo build --release -Zbuild-std=core --target bpfel-unknown-none
)
EBPF="$SRC/crates/honk-ebpf/target/bpfel-unknown-none/release/honk-ebpf"
readelf -S "$EBPF" | grep -q '\.BTF'
CHANNEL=$(sed -n 's/^channel[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$SRC/crates/honk-ebpf/rust-toolchain.toml")
printf '%s' "$CHANNEL" > "$EBPF.toolchain"
touch "$EBPF" "$EBPF.toolchain"

echo "==> fetching pinned doona UI"
DOONA_DIR=$(cd "$SRC" && ci/fetch-doona.sh)
export HONK_DOONA_DIR="$DOONA_DIR"
for edition in doona doona-lite; do
    src="$DOONA_DIR"
    [ "$edition" != "doona-lite" ] || src="${src}-lite"
    dest="$REPO/module/THIRD_PARTY/$edition"
    mkdir -p "$dest"
    cp -R "$src"/LICENSE "$src"/LICENSES "$src"/NOTICE "$src"/THIRD-PARTY-NOTICES.txt "$dest/"
done

echo "==> building upstream $TARGET core"
(
    cd "$SRC"
    ci/build-musl.sh honk-core --no-default-features --features "ebpf,rprx,clash-api,native-ui"
)

CORE="$SRC/target/$TARGET/release/honk-core"
readelf -h "$CORE" | grep -q "$( [ "$TARGET" = "aarch64-unknown-linux-musl" ] && echo AArch64 || echo X86-64 )"
if readelf -l "$CORE" | grep -q INTERP; then
    echo "error: core is not statically linked" >&2
    exit 1
fi

if [ "$TARGET" != "aarch64-unknown-linux-musl" ]; then
    mkdir -p "$REPO/dist"
    install -m 0755 "$CORE" "$REPO/dist/honk-core-$TARGET"
    echo "Built host-test core at $REPO/dist/honk-core-$TARGET; no ARM64 phone module was packaged."
    exit 0
fi

mkdir -p "$REPO/module/bin"
install -m 0755 "$CORE" "$REPO/module/bin/honk-core"
export HONK_SOURCE_TAG="daeuniverse/honk@$REF ($TARGET, stock-full, source build)"
echo "==> packaging ARM64 phone module"
python3 "$REPO/scripts/package.py" --binary "$REPO/module/bin/honk-core" --require-binary
