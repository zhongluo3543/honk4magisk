#!/usr/bin/env bash
# Reproduce Android's netId-based ip rule shape and prove that honk's
# 0x200000 falls through to the main table while its old 0x100 does not.
set -euo pipefail

REPO=${1:-$(cd "$(dirname "$0")/.." && pwd)}
NS=fwmark-test
HOST_IF=fwmark0
PEER_IF=fwmark1
SERVER_PID=

[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }

cleanup() {
    [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true
    ip link del "$HOST_IF" 2>/dev/null || true
    ip netns del "$NS" 2>/dev/null || true
}
trap cleanup EXIT

ip netns del "$NS" 2>/dev/null || true
ip link del "$HOST_IF" 2>/dev/null || true
ip netns add "$NS"
ip link add "$HOST_IF" type veth peer name "$PEER_IF"
ip link set "$PEER_IF" netns "$NS"
ip addr add 10.98.0.1/24 dev "$HOST_IF"
ip link set "$HOST_IF" up
ip netns exec "$NS" ip link set lo up
ip netns exec "$NS" ip addr add 10.98.0.2/24 dev "$PEER_IF"
ip netns exec "$NS" ip link set "$PEER_IF" up

# Android-style: netId 0 uses main/default; anything else falls to unreachable.
ip netns exec "$NS" ip rule add from all fwmark 0x0/0xffff iif lo lookup main pref 15000
ip netns exec "$NS" ip rule add from all fwmark 0x0/0xffff iif lo lookup main pref 16000
ip netns exec "$NS" ip rule add from all unreachable pref 32000
ip netns exec "$NS" ip route show table main

python3 "$REPO/scripts/fwmark_server.py" >/tmp/fwmark-server.log 2>&1 &
SERVER_PID=$!
sleep 0.5
ip netns exec "$NS" python3 "$REPO/scripts/fwmark_client.py"
