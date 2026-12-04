#!/system/bin/sh
# Shared paths and helpers for honk4magisk. Sourced by honk-ctl.

# KernelSU's WebUI/action shells do not always inherit the root manager PATH;
# use absolute locations first and keep the caller's PATH as a fallback.
PATH=/system/bin:/system/xbin:/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:${PATH:-/system/bin}
export PATH

HONK_DIR=${HONK_DIR:-/data/adb/honk}
HONK_BIN=${HONK_BIN:-$HONK_DIR/bin/honk-core}
HONK_CONF=${HONK_CONF:-$HONK_DIR/config.dae}
HONK_RUN=${HONK_RUN:-$HONK_DIR/run}
HONK_PIN=${HONK_PIN:-$HONK_DIR/bpf}
HONK_PID=$HONK_RUN/honk.pid
HONK_LOCK=$HONK_RUN/honk-core.lock
HONK_LOG=$HONK_RUN/honk.log
HONK_SERVICE_LOG=$HONK_RUN/service.log
HONK_DIAG=$HONK_RUN/diag.txt
HONK_WATCH_PID=$HONK_RUN/watch.pid
MODDIR=${MODDIR:-/data/adb/modules/honk4magisk}

# Defaults; honk.conf may override them.
HONK_ALLOW_LEGACY_KERNEL=${HONK_ALLOW_LEGACY_KERNEL:-0}
HONK_MANAGE_PRIVATE_DNS=${HONK_MANAGE_PRIVATE_DNS:-0}
HONK_SET_PERMISSIVE=${HONK_SET_PERMISSIVE:-0}
HONK_PAUSE_ON_VPN=${HONK_PAUSE_ON_VPN:-1}
HONK_SELF_TEST=${HONK_SELF_TEST:-1}
HONK_SELF_TEST_URLS=${HONK_SELF_TEST_URLS:-'http://www.baidu.com http://www.qq.com'}
HONK_FLUSH_OEM_FW=${HONK_FLUSH_OEM_FW:-0}
HONK_LOG_LEVEL=${HONK_LOG_LEVEL:-info}
HONK_API_PORT=${HONK_API_PORT:-9527}
HONK_WAN_AUTO=${HONK_WAN_AUTO:-1}
HONK_CELLULAR_ONLY=${HONK_CELLULAR_ONLY:-1}
HONK_SKIP_CGROUP=${HONK_SKIP_CGROUP:-1}
HONK_QUIC_GSO=${HONK_QUIC_GSO:-0}
HONK_CA_BUNDLE=${HONK_CA_BUNDLE:-$HONK_DIR/ca-certificates.crt}
HONK_GEO_BASE=${HONK_GEO_BASE:-https://cdn.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release}
HONK_BIN_URL=${HONK_BIN_URL:-}
HONK_BIN_SHA256=${HONK_BIN_SHA256:-}

export HONK_DIR HONK_BIN HONK_CONF HONK_RUN HONK_PIN HONK_PID HONK_LOCK
export HONK_LOG HONK_SERVICE_LOG HONK_DIAG HONK_WATCH_PID MODDIR

have() {
    command -v "$1" >/dev/null 2>&1
}

get_prop() {
    getprop "$1" 2>/dev/null
}

ensure_dirs() {
    mkdir -p "$HONK_DIR" "$HONK_RUN" "$HONK_DIR/bin" "$HONK_DIR/state" "$HONK_DIR/config.d" "$HONK_DIR/bpf" || return 1
    chmod 0755 "$HONK_DIR" "$HONK_RUN" "$HONK_DIR/bin" "$HONK_DIR/state" "$HONK_DIR/config.d" 2>/dev/null
}

source_conf() {
    if [ -f "$HONK_DIR/honk.conf" ]; then
        . "$HONK_DIR/honk.conf"
    fi
    : "${HONK_ALLOW_LEGACY_KERNEL:=0}"
    : "${HONK_MANAGE_PRIVATE_DNS:=0}"
    : "${HONK_SET_PERMISSIVE:=0}"
    : "${HONK_PAUSE_ON_VPN:=1}"
    : "${HONK_SELF_TEST:=1}"
    : "${HONK_SELF_TEST_URLS:='http://www.baidu.com http://www.qq.com'}"
    : "${HONK_FLUSH_OEM_FW:=0}"
    : "${HONK_LOG_LEVEL:=info}"
    : "${HONK_API_PORT:=9527}"
    : "${HONK_WAN_AUTO:=1}"
    : "${HONK_CELLULAR_ONLY:=1}"
    : "${HONK_SKIP_CGROUP:=1}"
    : "${HONK_QUIC_GSO:=0}"
    : "${HONK_CA_BUNDLE:=$HONK_DIR/ca-certificates.crt}"
    : "${HONK_GEO_BASE:=https://cdn.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release}"
    : "${HONK_BIN_URL:=}"
    : "${HONK_BIN_SHA256:=}"
    export HONK_ALLOW_LEGACY_KERNEL HONK_MANAGE_PRIVATE_DNS
    export HONK_SET_PERMISSIVE HONK_PAUSE_ON_VPN HONK_SELF_TEST
    export HONK_SELF_TEST_URLS HONK_FLUSH_OEM_FW HONK_LOG_LEVEL HONK_API_PORT
    export HONK_WAN_AUTO HONK_CELLULAR_ONLY HONK_SKIP_CGROUP
    export HONK_QUIC_GSO HONK_CA_BUNDLE HONK_GEO_BASE
    export HONK_BIN_URL HONK_BIN_SHA256
}

log() {
    level=$1
    shift
    line="$(date '+%Y-%m-%d %H:%M:%S') [$level] $*"
    mkdir -p "$HONK_RUN" 2>/dev/null
    printf '%s\n' "$line" >> "$HONK_SERVICE_LOG" 2>/dev/null
    printf '%s\n' "$line" >&2
}

die() {
    log ERROR "$*"
    exit 1
}

pid_is_alive() {
    [ -n "$1" ] && kill -0 "$1" 2>/dev/null
}

proc_cmdline() {
    tr '\000' ' ' < "/proc/$1/cmdline" 2>/dev/null
}

# List PIDs whose argv contains the pattern. pgrep is much faster than
# shelling out `tr` for every /proc entry (the old stop loop could take a
# minute on a busy Android /proc).
pids_matching() {
    pattern=$1
    if have pgrep; then
        pgrep -f "$pattern" 2>/dev/null
    else
        ps -A -o PID,ARGS 2>/dev/null \
            | awk -v p="$pattern" 'index($0, p) && $1 != "PID" {print $1}'
    fi
}

kill_all_matching() {
    pattern=$1
    signal=${2:-TERM}
    for pid in $(pids_matching "$pattern"); do
        [ "$pid" = "$$" ] && continue
        [ "$pid" = "${PPID:-}" ] && continue
        kill -"$signal" "$pid" 2>/dev/null
    done
}

matching_alive() {
    for pid in $(pids_matching "$1"); do
        [ "$pid" = "$$" ] && continue
        [ "$pid" = "${PPID:-}" ] && continue
        return 0
    done
    return 1
}

read_pid() {
    pid=""
    if [ -f "$HONK_PID" ]; then
        pid=$(cat "$HONK_PID" 2>/dev/null)
    fi
    if [ -z "$pid" ] && [ -f "$HONK_LOCK" ]; then
        # The binary publishes its PID in the instance lock; this recovers
        # control after a crash that lost the separate pid file.
        pid=$(head -n 1 "$HONK_LOCK" 2>/dev/null)
    fi
    case "$pid" in
        ''|*[!0-9]*) return 1 ;;
    esac
    printf '%s\n' "$pid"
}

is_running() {
    pid=$(read_pid) || return 1
    pid_is_alive "$pid" || return 1
    case "$(proc_cmdline "$pid")" in
        *honk-core*) return 0 ;;
        *)
            # A stale PID file must never make stop/status target an unrelated
            # process after a reboot with PID reuse.
            rm -f "$HONK_PID"
            return 1
            ;;
    esac
}

api_ok() {
    url="http://127.0.0.1:$HONK_API_PORT/api"
    if have curl; then
        curl -fsS --max-time 2 "$url" >/dev/null 2>&1 && return 0
    fi
    if have wget; then
        wget -q -T 2 -O /dev/null "$url" >/dev/null 2>&1 && return 0
    fi
    if have nc; then
        nc -z -w 1 127.0.0.1 "$HONK_API_PORT" >/dev/null 2>&1 && return 0
    fi
    return 1
}

api_url() {
    printf 'http://127.0.0.1:%s/ui/\n' "$HONK_API_PORT"
}

connectivity_ok() {
    [ "$HONK_SELF_TEST" = "1" ] || return 0
    if have nc; then
        for target in www.baidu.com:80 www.qq.com:80 223.5.5.5:53; do
            host=${target%:*}
            port=${target##*:}
            nc -z -w 3 "$host" "$port" >/dev/null 2>&1 && return 0
        done
    fi
    if ! have wget && ! have curl; then
        log WARN "no nc/wget/curl; skipping post-start connectivity self-test"
        return 0
    fi
    for url in $HONK_SELF_TEST_URLS; do
        if have wget; then
            wget -q -T 3 -O /dev/null "$url" >/dev/null 2>&1 && return 0
        fi
        if have curl; then
            curl -fsS --max-time 3 -o /dev/null "$url" >/dev/null 2>&1 && return 0
        fi
    done
    return 1
}

wait_api() {
    seconds=${1:-60}
    i=0
    limit=$((seconds * 2))
    while [ "$i" -lt "$limit" ]; do
        api_ok && return 0
        is_running || return 1
        sleep 0.5 2>/dev/null || sleep 1
        i=$((i + 1))
    done
    return 1
}

mountpoint_check() {
    path=$1
    if have mountpoint; then
        mountpoint -q "$path" >/dev/null 2>&1 && return 0
    fi
    grep -q " $path " /proc/mounts 2>/dev/null
}

mount_bpf() {
    ensure_dirs || die "cannot create $HONK_DIR"
    if mountpoint_check "$HONK_PIN"; then
        case "$HONK_PIN" in
            "$HONK_DIR"/*|/sys/fs/bpf/honk4magisk)
                # A previous engine may have left pinned maps behind. The
                # engine is stopped here; a private mount must be recreated
                # cleanly or the next BPF_OBJ_PIN can return EPERM.
                log INFO "clearing stale bpffs pins at $HONK_PIN"
                if [ "$HONK_PIN" = "$HONK_DIR/bpf" ]; then
                    umount "$HONK_PIN" >/dev/null 2>&1
                    rm -rf "$HONK_PIN" 2>/dev/null
                    mkdir -p "$HONK_PIN" 2>/dev/null
                else
                    rm -rf "$HONK_PIN"/* 2>/dev/null
                fi
                ;;
            *)
                log INFO "bpffs already mounted at $HONK_PIN"
                ;;
        esac
        if mountpoint_check "$HONK_PIN"; then
            printf '1\n' > "$HONK_RUN/bpf-mounted"
            return 0
        fi
    fi
    mkdir -p "$HONK_PIN" 2>/dev/null
    if mount -t bpf bpf "$HONK_PIN" >/dev/null 2>&1; then
        printf '1\n' > "$HONK_RUN/bpf-mounted"
        log INFO "mounted bpffs at $HONK_PIN"
        return 0
    fi
    # Fall back to a private subdirectory of the system bpffs. Clear only a
    # path we own; never `rm -rf /sys/fs/bpf/*` (netd owns maps there).
    HONK_PIN=/sys/fs/bpf/honk4magisk
    mkdir -p "$HONK_PIN" 2>/dev/null
    rm -rf "$HONK_PIN"/* 2>/dev/null
    if [ ! -d "$HONK_PIN" ]; then
        HONK_PIN=/sys/fs/bpf
        log WARN "private pin root unavailable; using shared /sys/fs/bpf (map names may collide)"
    else
        log WARN "private bpffs mount failed; using $HONK_PIN"
    fi
    printf '0\n' > "$HONK_RUN/bpf-mounted"
}

umount_bpf() {
    [ -f "$HONK_RUN/bpf-mounted" ] || return 0
    mounted=$(cat "$HONK_RUN/bpf-mounted" 2>/dev/null)
    if [ "$mounted" = "1" ] && mountpoint_check "$HONK_PIN"; then
        umount "$HONK_PIN" >/dev/null 2>&1 && log INFO "unmounted bpffs at $HONK_PIN"
    fi
    rm -f "$HONK_RUN/bpf-mounted"
}

save_private_dns() {
    [ "$HONK_MANAGE_PRIVATE_DNS" = "1" ] || return 0
    current=$(settings get global private_dns_mode 2>/dev/null)
    case "$current" in
        ''|null|off) return 0 ;;
    esac
    printf '%s\n' "$current" > "$HONK_RUN/private_dns_mode"
    settings put global private_dns_mode off >/dev/null 2>&1 \
        && log INFO "Private DNS saved ($current) and disabled" \
        || log WARN "failed to disable Private DNS (was $current)"
}

restore_private_dns() {
    [ -f "$HONK_RUN/private_dns_mode" ] || return 0
    saved=$(cat "$HONK_RUN/private_dns_mode" 2>/dev/null)
    current=$(settings get global private_dns_mode 2>/dev/null)
    case "$saved" in
        ''|null|off) ;;
        *)
            if [ "$current" = "off" ]; then
                settings put global private_dns_mode "$saved" >/dev/null 2>&1 \
                    && log INFO "Private DNS restored to $saved" \
                    || log WARN "failed to restore Private DNS to $saved"
            else
                log INFO "Private DNS changed while running; leaving $current"
            fi
            ;;
    esac
    rm -f "$HONK_RUN/private_dns_mode"
}

save_selinux() {
    [ "$HONK_SET_PERMISSIVE" = "1" ] || return 0
    current=$(getenforce 2>/dev/null)
    case "$current" in
        Enforcing)
            printf '%s\n' "$current" > "$HONK_RUN/selinux_mode"
            if setenforce 0 >/dev/null 2>&1; then
                log WARN "SELinux set permissive for this run (HONK_SET_PERMISSIVE=1)"
            else
                log ERROR "failed to set SELinux permissive"
            fi
            ;;
        *) : ;;
    esac
}

restore_selinux() {
    [ -f "$HONK_RUN/selinux_mode" ] || return 0
    saved=$(cat "$HONK_RUN/selinux_mode" 2>/dev/null)
    case "$saved" in
        Enforcing) setenforce 1 >/dev/null 2>&1 && log INFO "SELinux restored to Enforcing" ;;
    esac
    rm -f "$HONK_RUN/selinux_mode"
}

flush_oem_fw() {
    [ "$HONK_FLUSH_OEM_FW" = "1" ] || return 0
    have iptables || return 0
    for chain in fw_INPUT fw_OUTPUT fw_OUTPUT_oplus_dns; do
        iptables -t filter -F "$chain" >/dev/null 2>&1
        ip6tables -t filter -F "$chain" >/dev/null 2>&1
    done
    log INFO "flushed known OEM filter chains"
}

detect_vpn() {
    if have ip; then
        if ip -o link show up 2>/dev/null | awk -F': ' '{print $2}' | grep -Eq '^(tun|ppp|wg)'; then
            return 0
        fi
        if ip route show default 2>/dev/null | grep -Eq 'dev (tun|ppp|wg)'; then
            return 0
        fi
        if ip -6 route show default 2>/dev/null | grep -Eq 'dev (tun|ppp|wg)'; then
            return 0
        fi
    fi
    # /proc/net/route is IPv4-only but works without toybox ip.
    if [ -r /proc/net/route ]; then
        awk 'NR>1 && $2=="00000000" {print $1}' /proc/net/route 2>/dev/null \
            | grep -Eq '^(tun|ppp|wg)' && return 0
    fi
    return 1
}

is_cellular_iface() {
    case "${1:-}" in
        rmnet_data[0-9]*) return 0 ;;
        *) return 1 ;;
    esac
}

default_iface() {
    if have ip; then
        # Android's main table often has no default route; the active network
        # is selected by fwmark rules. ip route get uses the same lookup as a
        # normal unmarked root socket and is authoritative.
        for target in 223.5.5.5 8.8.8.8; do
            line=$(ip route get "$target" 2>/dev/null | head -n 1)
            iface=$(printf '%s\n' "$line" | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')
            if [ -n "$iface" ]; then
                printf '%s\n' "$iface"
                return 0
            fi
        done
        line=$(ip -6 route get 2001:4860:4860::8888 2>/dev/null | head -n 1)
        iface=$(printf '%s\n' "$line" | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')
        if [ -n "$iface" ]; then
            printf '%s\n' "$iface"
            return 0
        fi
        iface=$(ip route show default 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')
        if [ -n "$iface" ]; then
            printf '%s\n' "$iface"
            return 0
        fi
    fi
    if [ -r /proc/net/route ]; then
        iface=$(awk 'NR>1 && $2=="00000000" {print $1; exit}' /proc/net/route 2>/dev/null)
        if [ -n "$iface" ]; then
            printf '%s\n' "$iface"
            return 0
        fi
    fi
    return 1
}

prepare_ca_bundle() {
    target=$HONK_CA_BUNDLE
    # Unique temp: a manual start and the watcher used to race on one temp
    # name, producing a misleading "no system CA bundle" warning.
    tmp="$target.$$.tmp"
    : > "$tmp" 2>/dev/null || return 1
    for dir in /apex/com.android.conscrypt/cacerts /system/etc/security/cacerts /data/misc/keychain/cacerts-added; do
        [ -d "$dir" ] || continue
        for f in "$dir"/*.0 "$dir"/*.pem; do
            [ -f "$f" ] || continue
            cat "$f" >> "$tmp" 2>/dev/null
        done
    done
    if [ -s "$tmp" ]; then
        mv -f "$tmp" "$target" || { rm -f "$tmp"; return 1; }
        chmod 0600 "$target" 2>/dev/null
        count=$(grep -c 'BEGIN CERTIFICATE' "$target" 2>/dev/null)
        export SSL_CERT_FILE="$target"
        export SSL_CERT_DIR="/system/etc/security/cacerts"
        log INFO "CA bundle ready ($count certs at $target)"
        return 0
    fi
    rm -f "$tmp"
    # Desktop/WSL fallback for local validation.
    if [ -r /etc/ssl/certs/ca-certificates.crt ]; then
        cp -f /etc/ssl/certs/ca-certificates.crt "$target" 2>/dev/null
        chmod 0600 "$target" 2>/dev/null
        export SSL_CERT_FILE="$target"
        log INFO "CA bundle from /etc/ssl/certs/ca-certificates.crt"
        return 0
    fi
    log WARN "no CA certificates found; subscription HTTP will fail"
    return 1
}

update_wan_config() {
    [ "$HONK_WAN_AUTO" = "1" ] || return 0
    iface=$(default_iface)
    if [ -z "$iface" ]; then
        log WARN "no default interface yet; leaving wan_interface unchanged"
        return 0
    fi
    [ -f "$HONK_CONF" ] || return 1
    if ! grep -q '^[[:space:]]*wan_interface:' "$HONK_CONF" 2>/dev/null; then
        log WARN "config has no wan_interface line; leaving it unchanged"
        return 0
    fi
    if sed -i "s|^[[:space:]]*wan_interface:.*|    wan_interface: $iface|" "$HONK_CONF" 2>/dev/null; then
        log INFO "wan_interface set to $iface"
        return 0
    fi
    log ERROR "failed to update wan_interface in $HONK_CONF"
    return 1
}

rotate_log() {
    for file in "$HONK_LOG" "$HONK_SERVICE_LOG"; do
        [ -f "$file" ] || continue
        size=$(wc -c < "$file" 2>/dev/null | tr -d ' ')
        case "$size" in
            ''|*[!0-9]*) continue ;;
        esac
        if [ "$size" -gt 5242880 ]; then
            mv -f "$file" "$file.1" 2>/dev/null
        fi
    done
}

cleanup_datapath() {
    if have ip; then
        ip link del dae0 >/dev/null 2>&1
        ip link del dae0peer >/dev/null 2>&1
        ip netns del daens >/dev/null 2>&1
    fi
    rm -f /var/run/netns/daens 2>/dev/null
}

kill_quietly() {
    pid=$1
    [ -n "$pid" ] || return 0
    kill -TERM "$pid" 2>/dev/null
    i=0
    while pid_is_alive "$pid" && [ "$i" -lt 60 ]; do
        sleep 0.5 2>/dev/null || sleep 1
        i=$((i + 1))
    done
    if pid_is_alive "$pid"; then
        kill -KILL "$pid" 2>/dev/null
        sleep 1
    fi
}
