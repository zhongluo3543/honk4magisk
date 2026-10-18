#!/usr/bin/env bash
# Load the real eBPF datapath on a 6.6 kernel inside a throwaway netns.
# This is a host validation, not an Android test. Run as root on Linux/WSL:
#   sudo scripts/run-real-ebpf-test.sh <x86_64-honk-core> <repo>
set -euo pipefail

BIN=${1:?honk-core path}
REPO=${2:?repo path}
OUT=${TMPDIR:-/tmp}/honk4magisk-real
PIN=${TMPDIR:-/tmp}/honk4magisk-bpf
PORT=${PORT:-19528}
LOCK_DIR=/data/adb/honk/run

[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }

mkdir -p "$LOCK_DIR" "$OUT" "$PIN"
python3 "$REPO/scripts/mock-config-test.py" \
    --repo "$REPO" --out "$OUT" --port "$PORT" --wan veth1 >/dev/null
rm -f "$OUT"/honk.log "$OUT"/service.log
if ! mountpoint -q "$PIN"; then
    mount -t bpf bpf "$PIN"
    mounted=1
else
    mounted=0
fi
cleanup_mount() {
    [ "$mounted" = "1" ] && umount "$PIN" 2>/dev/null || true
}
trap cleanup_mount EXIT

echo "== launching real eBPF datapath in a netns =="
unshare -n bash -c '
set -u
ip link set lo up
ip link add veth1 type veth peer name veth0
ip addr add 10.99.0.2/24 dev veth1
ip addr add 10.99.0.1/24 dev veth0
ip link set veth1 up
ip link set veth0 up
ip route add default via 10.99.0.1

export HONK_ALLOW_LEGACY_KERNEL=1
export HONK_SKIP_CGROUP=1
export HONK_VMLINUX_BTF=/sys/kernel/btf/vmlinux
export RUST_LOG=info
"$1" --config "$2/config.dae" --data-dir "$2" \
    --bpf-pin-root "$3" --log-file "$2/honk.log" \
    >"$2/service.log" 2>&1 &
pid=$!
for i in $(seq 1 60); do
    if curl -fsS --max-time 2 "http://127.0.0.1:'"$PORT"'/api" >/dev/null 2>&1; then
        break
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
        break
    fi
    sleep 0.5
done
echo "-- process --"
if kill -0 "$pid" 2>/dev/null; then echo "alive pid=$pid"; else echo "exited"; fi
echo "-- links --"
ip -o link show 2>&1 | head -n 20
echo "-- qdisc --"
tc qdisc show dev veth1 2>&1
echo "-- tc egress --"
tc filter show dev veth1 egress 2>&1 | head -n 40
echo "-- api --"
curl -fsS --max-time 3 "http://127.0.0.1:'"$PORT"'/api" 2>&1 | head -c 400; echo
echo "-- log --"
tail -n 80 "$2/honk.log" 2>&1
echo "-- service --"
tail -n 40 "$2/service.log" 2>&1
kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true
' bash "$BIN" "$OUT" "$PIN"
