#!/system/bin/sh
# Keep /data/adb/honk (config, logs, state) so reinstalling preserves the
# user's nodes and administrator. Remove it manually for a clean uninstall:
#   rm -rf /data/adb/honk

HONK_DIR=/data/adb/honk

if [ -x "$HONK_DIR/scripts/honk-ctl" ]; then
    "$HONK_DIR/scripts/honk-ctl" stop >/dev/null 2>&1
fi
if [ -f "$HONK_DIR/run/watch.pid" ]; then
    kill -TERM "$(cat "$HONK_DIR/run/watch.pid" 2>/dev/null)" >/dev/null 2>&1
fi
rm -f "$HONK_DIR/run/watch.pid" "$HONK_DIR/run/honk.pid" "$HONK_DIR/run/honk-core.lock"
for f in /data/adb/ksu/bin/honk-ctl /data/adb/ap/bin/honk-ctl /data/adb/magisk/honk-ctl; do
    [ -f "$f" ] || continue
    grep -q '/data/adb/honk/scripts/honk-ctl' "$f" 2>/dev/null && rm -f "$f"
done
exit 0
