#!/usr/bin/env bash
# Host-netns real-eBPF load test using a dummy WAN interface. This avoids the
# new-netns sysfs visibility issue and is suitable for WSL/Linux validation.
# Run as root: sudo scripts/run-real-ebpf-host-test.sh <honk-core> <repo>
set -euo pipefail

BIN=${1:?honk-core path}
REPO=${2:?repo path}
OUT=${TMPDIR:-/tmp}/honk4magisk-host
PIN=${TMPDIR:-/tmp}/honk4magisk-host-bpf
PORT=${PORT:-19529}
IFACE=${IFACE:-honkwan0}
LOCK_DIR=/data/adb/honk/run

[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }

cleanup() {
    [ -n "${pid:-}" ] && kill "$pid" 2>/dev/null || true
    [ -n "${pid:-}" ] && wait "$pid" 2>/dev/null || true
    ip link del "$IFACE" 2>/dev/null || true
    ip link del dae0 2>/dev/null || true
    ip link del dae0peer 2>/dev/null || true
    [ "${mounted:-0}" = "1" ] && umount "$PIN" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$LOCK_DIR" "$OUT" "$PIN"
python3 "$REPO/scripts/mock-config-test.py" \
    --repo "$REPO" --out "$OUT" --port "$PORT" --wan "$IFACE" >/dev/null
rm -f "$OUT"/*.log

ip link del "$IFACE" 2>/dev/null || true
ip link add "$IFACE" type dummy
ip addr add 10.99.0.2/24 dev "$IFACE"
ip link set "$IFACE" up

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
pid=$!

for _ in $(seq 1 120); do
    if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/api" >/dev/null 2>&1; then
        break
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
        break
    fi
    sleep 0.5
done

echo "== process =="
if kill -0 "$pid" 2>/dev/null; then echo "alive pid=$pid"; else echo "exited"; fi
echo "== links =="
ip -o link show | sed -n '1,20p'
echo "== dae0 =="
ip -d link show dae0 2>&1 | head -n 10 || true
echo "== qdisc/filter on $IFACE =="
tc qdisc show dev "$IFACE" 2>&1 || true
tc filter show dev "$IFACE" egress 2>&1 | head -n 30 || true
echo "== api =="
curl -fsS --max-time 3 "http://127.0.0.1:$PORT/api" 2>&1 | head -c 400 || true; echo
echo "== log =="
tail -n 100 "$OUT/honk.log" 2>&1
echo "== service =="
tail -n 60 "$OUT/service.log" 2>&1
