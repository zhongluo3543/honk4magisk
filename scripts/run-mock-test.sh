#!/usr/bin/env bash
# Run the patched native binary with --mock-ebpf against the module config.
# Usage: run-mock-test.sh <honk-core> <repo>
set -euo pipefail

BIN=${1:?honk-core path}
REPO=${2:?repo path}
OUT=${TMPDIR:-/tmp}/honk4magisk-mock
PORT=${PORT:-19527}

python3 "$REPO/scripts/mock-config-test.py" --repo "$REPO" --out "$OUT" --port "$PORT" >/dev/null
rm -f "$OUT"/*.log "$OUT"/service.log
"$BIN" --mock-ebpf --config "$OUT/config.dae" --data-dir "$OUT" \
    >"$OUT/service.log" 2>&1 &
pid=$!
cleanup() { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; }
trap cleanup EXIT

for _ in $(seq 1 40); do
    if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/api" >/dev/null 2>&1; then
        break
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
        echo "honk-core exited during startup" >&2
        tail -n 40 "$OUT/service.log" >&2
        exit 1
    fi
    sleep 0.5
done

echo "== /api =="
curl -fsS "http://127.0.0.1:$PORT/api" | head -c 600; echo
echo "== /ui/ =="
curl -fsS "http://127.0.0.1:$PORT/ui/" | grep -oiE '<title>[^<]+|doona|honk' | head -n 5
echo "== logs =="
grep -iE 'error|warn|running|applied|native' "$OUT/service.log" | tail -n 20 || true
echo "mock smoke test passed"
