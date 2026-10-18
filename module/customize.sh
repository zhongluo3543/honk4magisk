#!/sbin/sh
# Magisk / KernelSU / APatch installer customization.

SKIPUNZIP=0
ASH_STANDALONE=1
umask 0077

HONK_DIR=/data/adb/honk

if command -v ui_print >/dev/null 2>&1; then
    :
else
    ui_print() { echo "$1"; }
fi

if [ "$BOOTMODE" = "false" ]; then
    ui_print "! Please install from Magisk, KernelSU or APatch"
    exit 1
fi

ui_print "- honk4magisk: eBPF transparent proxy (honk-core + doona)"
ui_print "- Android 15/16 arm64, KernelSU or Magisk"

# Stop a previous instance before replacing scripts/binary.
if [ -x "$HONK_DIR/scripts/honk-ctl" ]; then
    "$HONK_DIR/scripts/honk-ctl" stop >/dev/null 2>&1
fi

mkdir -p "$HONK_DIR/bin" "$HONK_DIR/run" "$HONK_DIR/state" "$HONK_DIR/bpf" "$HONK_DIR/scripts"

# Runtime scripts are kept outside the module directory so a module update
# cannot leave a running engine with mismatched helpers.
cp -f "$MODPATH"/scripts/* "$HONK_DIR/scripts/" 2>/dev/null
chmod 0755 "$HONK_DIR/scripts/"* 2>/dev/null
# Stop old watchers/engines with the NEW script. The pre-copy stop can only
# use the old helper and leaves duplicate watchers from a previous version.
if [ -x "$HONK_DIR/scripts/honk-ctl" ]; then
    "$HONK_DIR/scripts/honk-ctl" stop >/dev/null 2>&1
fi

# Preserve user configuration on upgrade; install defaults only when absent.
if [ ! -f "$HONK_DIR/config.dae" ]; then
    cp -f "$MODPATH/config/config.dae" "$HONK_DIR/config.dae"
fi
if [ ! -f "$HONK_DIR/honk.conf" ]; then
    cp -f "$MODPATH/config/honk.conf" "$HONK_DIR/honk.conf"
fi
# Binaries are either shipped in the zip or fetched with HONK_BIN_URL.
installed=0
if [ -f "$MODPATH/bin/honk-core" ]; then
    cp -f "$MODPATH/bin/honk-core" "$HONK_DIR/bin/honk-core"
    installed=1
elif [ -x "$HONK_DIR/bin/honk-core" ]; then
    installed=1
fi

if [ "$installed" = "0" ]; then
    ui_print "- honk-core not bundled; trying HONK_BIN_URL from honk.conf"
    if "$HONK_DIR/scripts/honk-ctl" fetch-binary; then
        installed=1
    else
        ui_print "! honk-core is missing."
        ui_print "! Download the patched aarch64 binary and place it at:"
        ui_print "!   $HONK_DIR/bin/honk-core (chmod 0755)"
        ui_print "! then run: su -c 'honk-ctl start'"
    fi
fi

if [ "$installed" = "1" ]; then
    chmod 0755 "$HONK_DIR/bin/honk-core"
    ui_print "- honk-core installed"
fi

# Make `su -c 'honk-ctl ...'` work from the root manager's PATH. These are
# tiny exec wrappers, not symlinks, so the helper can still find common.sh.
for dir in /data/adb/ksu/bin /data/adb/ap/bin /data/adb/magisk; do
    [ -d "$dir" ] || continue
    printf '#!/system/bin/sh\nexec /data/adb/honk/scripts/honk-ctl "$@"\n' > "$dir/honk-ctl" 2>/dev/null || continue
    chmod 0755 "$dir/honk-ctl" 2>/dev/null
done

chmod 0755 "$HONK_DIR" "$HONK_DIR/bin" "$HONK_DIR/run" "$HONK_DIR/state" "$HONK_DIR/bpf" 2>/dev/null
chmod 0600 "$HONK_DIR/config.dae" "$HONK_DIR/honk.conf" 2>/dev/null

set_perm_recursive "$MODPATH" 0 0 0755 0644 2>/dev/null
set_perm_recursive "$HONK_DIR" 0 0 0755 0600 2>/dev/null
chmod 0755 "$HONK_DIR/scripts/"* 2>/dev/null
set_perm "$HONK_DIR/scripts/honk-ctl" 0 0 0755 2>/dev/null
set_perm "$HONK_DIR/bin/honk-core" 0 0 0755 2>/dev/null
set_perm "$MODPATH/service.sh" 0 0 0755 2>/dev/null
set_perm "$MODPATH/uninstall.sh" 0 0 0755 2>/dev/null
set_perm "$MODPATH/action.sh" 0 0 0755 2>/dev/null

# Magisk's old lite path is unsupported; report instead of silently failing.
ui_print "- Next steps:"
ui_print "  1. Reboot, or run: su -c 'honk-ctl start'"
ui_print "  2. Open doona: http://127.0.0.1:9527/ui/"
ui_print "  3. Add a node, change routing fallback from direct to your group"
ui_print "  4. Diagnose with: su -c 'honk-ctl diag'"
