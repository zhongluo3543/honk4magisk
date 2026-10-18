#!/usr/bin/env bash
# Integrated control-plane test: honk-ctl start/status/stop with a real x86
# honk-core, a fake Android-style ip route, and a dummy wlan0.
# Run as root on Linux/WSL. Not part of the shipped module.
set -euo pipefail

BIN=${1:?x86 honk-core path}
REPO=${2:?repo path}
TEST=${TMPDIR:-/tmp}/honk-ctl-real-test
FAKE=$TEST/fake-bin
PORT=19534
REAL_IP=$(command -v ip)
[ -n "$REAL_IP" ] || { echo "ip not found" >&2; exit 1; }
[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }

cleanup() {
    if [ -x "$TEST/module/../scripts/honk-ctl" ]; then :; fi
    [ -x "$TEST/scripts/honk-ctl" ] && HONK_DIR="$TEST" HONK_BIN="$TEST/bin/honk-core" \
        HONK_CONF="$TEST/config.dae" HONK_RUN="$TEST/run" HONK_PIN="$TEST/bpf" \
        HONK_API_PORT="$PORT" MODDIR="$TEST/module" \
        bash "$REPO/module/scripts/honk-ctl" stop >/dev/null 2>&1 || true
    ip link del dae0 2>/dev/null || true
    ip link del dae0peer 2>/dev/null || true
    ip link del wlan0 2>/dev/null || true
    [ -f "$TEST/bpf-mounted" ] && umount "$TEST/bpf" 2>/dev/null || true
    rm -rf "$TEST"
}
trap cleanup EXIT

rm -rf "$TEST"
mkdir -p "$TEST/bin" "$TEST/run" "$TEST/bpf" "$TEST/module" "$FAKE"
cp "$REPO/module/scripts/"* "$TEST/scripts/" 2>/dev/null || true
mkdir -p "$TEST/scripts"
cp "$REPO/module/scripts/"* "$TEST/scripts/"
chmod 0755 "$TEST/scripts/"*
cp "$BIN" "$TEST/bin/honk-core"
chmod 0755 "$TEST/bin/honk-core"
cp "$REPO/module/config/config.dae" "$TEST/config.dae"
cp "$REPO/module/config/honk.conf" "$TEST/honk.conf"
sed -i "s|data_dir: '/data/adb/honk'|data_dir: '$TEST'|" "$TEST/config.dae"
sed -i "s|listen: '127.0.0.1:9527'|listen: '127.0.0.1:$PORT'|" "$TEST/config.dae"
sed -i 's/^HONK_SELF_TEST=1/HONK_SELF_TEST=0/' "$TEST/honk.conf"
sed -i 's/^HONK_MANAGE_PRIVATE_DNS=1/HONK_MANAGE_PRIVATE_DNS=0/' "$TEST/honk.conf"
sed -i 's/^HONK_PAUSE_ON_VPN=1/HONK_PAUSE_ON_VPN=0/' "$TEST/honk.conf"
sed -i "s/^HONK_API_PORT=9527/HONK_API_PORT=$PORT/" "$TEST/honk.conf"

cat >"$FAKE/ip" <<EOF
#!/bin/sh
if [ "\$1 \$2 \$3" = "route get 223.5.5.5" ]; then
    echo "223.5.5.5 via 10.97.0.1 dev wlan0 table wlan0 src 10.97.0.2"
    exit 0
fi
exec "$REAL_IP" "\$@"
EOF
chmod 0755 "$FAKE/ip"

ip link del wlan0 2>/dev/null || true
ip link add wlan0 type dummy
ip addr add 10.97.0.2/24 dev wlan0
ip link set wlan0 up
mkdir -p /data/adb/honk/run

export PATH="$FAKE:$PATH"
export HONK_DIR="$TEST"
export HONK_BIN="$TEST/bin/honk-core"
export HONK_CONF="$TEST/config.dae"
export HONK_RUN="$TEST/run"
export HONK_PIN="$TEST/bpf"
export HONK_API_PORT="$PORT"
export HONK_LOG_LEVEL=info
export MODDIR="$TEST/module"

echo "== start =="
bash "$TEST/scripts/honk-ctl" start
echo "== config wan =="
grep -E 'wan_interface' "$TEST/config.dae"
echo "== status =="
bash "$TEST/scripts/honk-ctl" status
echo "== eBPF markers =="
grep -E "eBPF loaded and attached|dae0 programs attached|tproxy_sk_lookup attached|honk-core is running" "$TEST/run/honk.log" | tail -n 10
echo "== stop =="
bash "$TEST/scripts/honk-ctl" stop
echo "integrated honk-ctl test passed"
