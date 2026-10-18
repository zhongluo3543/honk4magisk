#!/system/bin/sh
# Magisk/KernelSU late_start service.

umask 0077
PATH=/system/bin:/system/xbin:/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:${PATH:-/system/bin}
export PATH

MODDIR=${0%/*}
export MODDIR
HONK_DIR=/data/adb/honk
CTL=$HONK_DIR/scripts/honk-ctl

[ -x "$CTL" ] || exit 0
[ -f "$MODDIR/disable" ] && exit 0

mkdir -p "$HONK_DIR/run" 2>/dev/null

# Do not block boot: wait for the framework, then start in the background.
(
    i=0
    while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$i" -lt 180 ]; do
        sleep 2
        i=$((i + 1))
    done

    # Android's main table has no default route; ip route get uses the same
    # fwmark rules as a normal socket and is the reliable readiness probe.
    # If the network appears later, honk-ctl watch restarts with the new wan.
    i=0
    while [ "$i" -lt 30 ]; do
        if ip route get 223.5.5.5 2>/dev/null | grep -q ' dev '; then
            break
        fi
        sleep 2
        i=$((i + 1))
    done

    "$CTL" start --boot >> "$HONK_DIR/run/boot.log" 2>&1
    if command -v nohup >/dev/null 2>&1; then
        nohup "$CTL" watch >> "$HONK_DIR/run/watch.log" 2>&1 &
    else
        "$CTL" watch >> "$HONK_DIR/run/watch.log" 2>&1 &
    fi
) &
