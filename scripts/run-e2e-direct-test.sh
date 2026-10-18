#!/usr/bin/env bash
# End-to-end TCP test through the real eBPF datapath on a Linux/WSL kernel.
# A veth pair provides a fake WAN; a user-space echo server sits on the peer.
# Run as root: sudo scripts/run-e2e-direct-test.sh <honk-core> <repo>
set -euo pipefail

BIN=${1:?honk-core path}
REPO=${2:?repo path}
OUT=${TMPDIR:-/tmp}/honk4magisk-e2e
PIN=${TMPDIR:-/tmp}/honk4magisk-e2e-bpf
PORT=${PORT:-19531}
IFACE=${IFACE:-honkwan0}
PEER=${PEER:-honkpeer0}
NS=${NS:-honk-e2e-ns}
TARGET=203.0.113.1

[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }

cleanup() {
    [ -n "${honk_pid:-}" ] && kill "$honk_pid" 2>/dev/null || true
    [ -n "${honk_pid:-}" ] && wait "$honk_pid" 2>/dev/null || true
    [ -n "${server_pid:-}" ] && kill "$server_pid" 2>/dev/null || true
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

ip netns exec "$NS" python3 "$REPO/scripts/e2e_server.py" >"$OUT/server.log" 2>&1 &
server_pid=$!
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
export RUST_LOG=info
"$BIN" --config "$OUT/config.dae" --data-dir "$OUT" \
    --bpf-pin-root "$PIN" --log-file "$OUT/honk.log" \
    >"$OUT/service.log" 2>&1 &
honk_pid=$!

for _ in $(seq 1 120); do
    if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/api" >/dev/null 2>&1; then
        break
    fi
    if ! kill -0 "$honk_pid" 2>/dev/null; then
        echo "honk-core exited" >&2
        tail -n 80 "$OUT/honk.log" >&2 || true
        exit 1
    fi
    sleep 0.5
done

if [ "${CRASH_TEST:-0}" = "1" ]; then
    echo "== SIGKILL honk and re-test direct =="
    kill -9 "$honk_pid"
    wait "$honk_pid" 2>/dev/null || true
    sleep 1
    python3 "$REPO/scripts/e2e_client.py"
    echo "crash test passed: TCX detached and direct traffic resumed"
    exit 0
fi

echo "== client =="
python3 "$REPO/scripts/e2e_client.py"
echo "== server =="
cat "$OUT/server.log"
echo "== honk log (TCP) =="
grep -iE "TCP connection|proxy|direct|redirect|error" "$OUT/honk.log" | tail -n 30 || true
echo "e2e direct test passed"
