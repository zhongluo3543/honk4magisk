#!/usr/bin/env bash
# Exercise honk-ctl start/status/stop against a fake honk-core and fake
# Android settings, without touching a real device. Run as root on Linux/WSL.
set -euo pipefail

REPO=${1:-$(cd "$(dirname "$0")/.." && pwd)}
TEST=${TMPDIR:-/tmp}/honk-ctl-flow-test
FAKE=$TEST/fake-bin
STATE=$TEST/state
PORT=19532

[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }
rm -rf "$TEST"
mkdir -p "$TEST/bin" "$TEST/run" "$TEST/bpf" "$FAKE" "$STATE"

cat >"$FAKE/settings" <<'EOF'
#!/bin/sh
case "$1 $2 $3 $4" in
  "get global private_dns_mode "*)
    cat "$STATE_FILE" 2>/dev/null || echo off
    ;;
  "put global private_dns_mode off")
    echo off >"$STATE_FILE"
    ;;
  "put global private_dns_mode "*)
    echo "$4" >"$STATE_FILE"
    ;;
  *)
    exit 0
    ;;
esac
EOF
chmod 0755 "$FAKE/settings"

cat >"$TEST/bin/honk-core" <<EOF
#!/bin/sh
if [ "\$1" = "--version" ]; then
    echo "honk-core 0.0.0-fake"
    exit 0
fi
python3 "$REPO/scripts/fake-honk-server.py" "$PORT" &
child=\$!
trap 'kill \$child 2>/dev/null; exit 0' TERM INT
wait \$child
EOF
chmod 0755 "$TEST/bin/honk-core"

cp "$REPO/module/config/config.dae" "$TEST/config.dae"
cp "$REPO/module/config/honk.conf" "$TEST/honk.conf"
sed -i "s/listen: '127.0.0.1:9527'/listen: '127.0.0.1:$PORT'/" "$TEST/config.dae"
sed -i "s|data_dir: '/data/adb/honk'|data_dir: '$TEST'|" "$TEST/config.dae"
sed -i 's/^HONK_SELF_TEST=1/HONK_SELF_TEST=0/' "$TEST/honk.conf"
sed -i "s/^HONK_API_PORT=9527/HONK_API_PORT=$PORT/" "$TEST/honk.conf"
export PATH="$FAKE:$PATH"
export STATE_FILE="$STATE/private_dns_mode"
echo opportunistic >"$STATE_FILE"
export HONK_DIR="$TEST"
export HONK_BIN="$TEST/bin/honk-core"
export HONK_CONF="$TEST/config.dae"
export HONK_RUN="$TEST/run"
export HONK_PIN="$TEST/bpf"
export HONK_API_PORT="$PORT"
export MODDIR="$TEST/module"

echo "== start =="
bash "$REPO/module/scripts/honk-ctl" start
echo "== api =="
curl -fsS "http://127.0.0.1:$PORT/api"
echo
echo "== status =="
bash "$REPO/module/scripts/honk-ctl" status
echo "== stop =="
bash "$REPO/module/scripts/honk-ctl" stop
echo "== restored private dns =="
cat "$STATE_FILE"
echo
[ "$(cat "$STATE_FILE")" = "opportunistic" ] || { echo "DNS restore FAILED" >&2; exit 1; }

echo "== self-test rollback =="
echo opportunistic >"$STATE_FILE"
sed -i 's/^HONK_SELF_TEST=0/HONK_SELF_TEST=1/' "$TEST/honk.conf"
sed -i "s|^HONK_SELF_TEST_URLS=.*|HONK_SELF_TEST_URLS='http://127.0.0.1:9/'|" "$TEST/honk.conf"
cat >"$FAKE/nc" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod 0755 "$FAKE/nc"
if bash "$REPO/module/scripts/honk-ctl" start; then
    echo "self-test unexpectedly passed" >&2
    exit 1
fi
if bash "$REPO/module/scripts/honk-ctl" status | grep -q 'running:     yes'; then
    echo "honk-core still running after rollback" >&2
    exit 1
fi
[ "$(cat "$STATE_FILE")" = "opportunistic" ] || { echo "rollback DNS restore FAILED" >&2; exit 1; }
echo "self-test rollback passed"
echo "honk-ctl flow test passed"
