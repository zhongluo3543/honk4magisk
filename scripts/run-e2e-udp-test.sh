#!/usr/bin/env bash
# UDP end-to-end test through the real eBPF datapath on a Linux/WSL kernel.
# Run as root: sudo scripts/run-e2e-udp-test.sh <honk-core> <repo>
set -euo pipefail

BIN=${1:?honk-core path}
REPO=${2:?repo path}
OUT=${TMPDIR:-/tmp}/honk4magisk-e2e-udp
PIN=${TMPDIR:-/tmp}/honk4magisk-e2e-udp-bpf
PORT=${PORT:-19533}
IFACE=${IFACE:-honkudp0}
PEER=${PEER:-honkudp1}
NS=${NS:-honk-udp-ns}
TARGET=203.0.113.1
SERVER_PID=
HONK_PID=

[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }

cleanup() {
    [ -n "$HONK_PID" ] && kill "$HONK_PID" 2>/dev/null || true
    [ -n "$HONK_PID" ] && wait "$HONK_PID" 2>/dev/null || true
    [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true
    ip route del "$TARGET/32" 2>/dev/null || true
    ip link del "$IFACE" 2>/dev/null || true
    ip netns del "$NS" 2>/dev/null || true
    ip link del dae0 2>/dev/null || true
    ip link del dae0peer 2>/dev/null || true
    [ "${mounted:-0}" = "1" ] && umount "$PIN" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p /data/adb/honk/run "$OUT" "$PIN"
python3 "$REPO/scripts/mock-config-test.py" \
    --repo "$REPO" --out "$OUT" --port "$PORT" --wan "$IFACE" >/dev/null
rm -f "$OUT"/*.log "$OUT/server.log"

ip netns del "$NS" 2>/dev/null || true
ip link del "$IFACE" 2>/dev/null || true
ip netns add "$NS"
ip link add "$IFACE" type veth peer name "$PEER"
ip link set "$PEER" netns "$NS"
ip addr add 10.99.0.2/24 dev "$IFACE"
ip link set "$IFACE" up
ip netns exec "$NS" ip link set lo up
ip netns exec "$NS" ip addr add 10.99.0.1/24 dev "$PEER"
ip netns exec "$NS" ip addr add "$TARGET/32" dev "$PEER"
ip netns exec "$NS" ip link set "$PEER" up
ip route add "$TARGET/32" via 10.99.0.1 dev "$IFACE"

ip netns exec "$NS" python3 "$REPO/scripts/e2e_udp_server.py" >"$OUT/server.log" 2>&1 &
SERVER_PID=$!
sleep 0.5

if ! mountpoint -q "$PIN"; then
    mount -t bpf bpf "$PIN"
    mounted=1
else
    mounted=0
fi

export HONK_ALLOW_LEGACY_KERNEL=1
export HONK_SKIP_CGROUP=1
export HONK_VMLINUX_BTF=/sys/kernel/btf/vmlinux
export RUST_LOG=debug
"$BIN" --config "$OUT/config.dae" --data-dir "$OUT" \
    --bpf-pin-root "$PIN" --log-file "$OUT/honk.log" \
    >"$OUT/service.log" 2>&1 &
HONK_PID=$!

for _ in $(seq 1 120); do
    if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/api" >/dev/null 2>&1; then
        break
    fi
    if ! kill -0 "$HONK_PID" 2>/dev/null; then
        echo "honk-core exited" >&2
        tail -n 80 "$OUT/honk.log" >&2 || true
        exit 1
    fi
    sleep 0.5
done

echo "== UDP client =="
python3 "$REPO/scripts/e2e_udp_client.py"
echo "== UDP server =="
cat "$OUT/server.log"
echo "== honk UDP log =="
grep -iE "udp|proxy|direct|error" "$OUT/honk.log" | tail -n 30 || true
echo "e2e udp test passed"
