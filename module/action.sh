#!/system/bin/sh
# KernelSU/APatch action button: restart the engine and print status.
# Use absolute paths because the action shell's PATH is manager-specific.

PATH=/system/bin:/system/xbin:/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:${PATH:-/system/bin}
export PATH

HONK_DIR=/data/adb/honk
CTL=$HONK_DIR/scripts/honk-ctl

if [ ! -x "$CTL" ]; then
    echo "honk-ctl not found at $CTL"
    exit 1
fi

echo "== restart =="
"$CTL" restart 2>&1
rc=$?
echo "== status =="
"$CTL" status 2>&1
exit "$rc"
