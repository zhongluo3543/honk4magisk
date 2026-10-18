#!/system/bin/sh
# Read-only preflight checks for the Android datapath.

kernel_numbers() {
    release=$(uname -r 2>/dev/null)
    clean=$(printf '%s\n' "$release" | sed 's/[^0-9.].*$//')
    major=${clean%%.*}
    rest=${clean#*.}
    minor=${rest%%.*}
    patch=${rest#*.}
    [ "$patch" = "$rest" ] && patch=0
    patch=${patch%%.*}
    case "$major" in ''|*[!0-9]*) major=0 ;; esac
    case "$minor" in ''|*[!0-9]*) minor=0 ;; esac
    case "$patch" in ''|*[!0-9]*) patch=0 ;; esac
    printf '%s %s %s\n' "$major" "$minor" "$patch"
}

check_kernel() {
    set -- $(kernel_numbers)
    major=$1
    minor=$2
    patch=$3
    min_major=6
    min_minor=12
    min_patch=0
    if [ "$HONK_ALLOW_LEGACY_KERNEL" = "1" ]; then
        min_minor=6
        # 6.6.40 brought the bpf_redirect_peer LTS fix; 6.6.118 is what this
        # module is validated against. Older 6.6.y lacks the deferred inner-map
        # free and must not run compiled routing.
        min_patch=40
    fi
    if [ "$major" -lt "$min_major" ] \
        || { [ "$major" -eq "$min_major" ] && [ "$minor" -lt "$min_minor" ]; } \
        || { [ "$major" -eq "$min_major" ] && [ "$minor" -eq "$min_minor" ] && [ "$patch" -lt "$min_patch" ]; }; then
        log ERROR "kernel $(uname -r) is older than ${min_major}.${min_minor}.${min_patch}; honk's compiled routing is not supported"
        return 1
    fi
    if [ "$major" -eq 6 ] && [ "$minor" -lt 12 ]; then
        log WARN "kernel $(uname -r) uses HONK_ALLOW_LEGACY_KERNEL=1; the Android 6.6 port is experimental (validated on 6.6.118)"
    fi
    return 0
}

check_btf() {
    if [ ! -r /sys/kernel/btf/vmlinux ]; then
        log ERROR "/sys/kernel/btf/vmlinux is missing; honk needs CONFIG_DEBUG_INFO_BTF"
        return 1
    fi
    return 0
}

check_config_gz() {
    if [ ! -r /proc/config.gz ]; then
        log WARN "/proc/config.gz is not readable; skipping kernel option check"
        return 0
    fi
    cfg_file="$HONK_RUN/kernel.config"
    if zcat /proc/config.gz > "$cfg_file" 2>/dev/null; then
        :
    elif gzip -dc /proc/config.gz > "$cfg_file" 2>/dev/null; then
        :
    else
        log WARN "could not decompress /proc/config.gz"
        rm -f "$cfg_file"
        return 0
    fi
    [ -s "$cfg_file" ] || { log WARN "decompressed kernel config is empty"; return 0; }
    missing=""
    for opt in CONFIG_BPF_SYSCALL CONFIG_NET_CLS_BPF CONFIG_NET_SCH_INGRESS CONFIG_NET_CLS_ACT CONFIG_VETH CONFIG_DEBUG_INFO_BTF; do
        grep -q "^${opt}=y" "$cfg_file" || missing="$missing $opt"
    done
    if [ -n "$missing" ]; then
        log WARN "kernel options not found (vendor config may differ):$missing"
    fi
    grep -q '^CONFIG_NF_TABLES=y' "$cfg_file" || log WARN "CONFIG_NF_TABLES is absent; NFQUEUE stays disabled (expected on Android)"
    return 0
}

check_tools() {
    if ! have ip; then
        log WARN "ip command not found; diagnostics and VPN detection are degraded"
    fi
    if ! have tc; then
        log WARN "tc command not found; honk uses netlink directly, so this is not fatal"
    fi
    return 0
}

check_namespaces() {
    if have unshare; then
        if unshare -n true >/dev/null 2>&1; then
            return 0
        fi
        # The toybox CLI can lack -n even when unshare(CLONE_NEWNET) works;
        # do not block startup on a probe that is only advisory.
        log WARN "unshare -n test failed; honk will still try to create daens (check SELinux if startup fails)"
        return 0
    fi
    log WARN "unshare not found; cannot prove network-namespace support"
    return 0
}

check_selinux() {
    mode=$(getenforce 2>/dev/null)
    case "$mode" in
        Enforcing)
            if [ "$HONK_SET_PERMISSIVE" = "1" ]; then
                log WARN "SELinux is Enforcing; honk-ctl will set it permissive for this run and restore it on stop"
            else
                log WARN "SELinux is Enforcing; KernelSU's su domain may deny bpf/tc/netns. If startup fails, allow the su domain, set HONK_SET_PERMISSIVE=1, or use a permissive kernel."
            fi
            ;;
        Permissive|Disabled)
            log INFO "SELinux: $mode"
            ;;
        *)
            log WARN "SELinux state unknown"
            ;;
    esac
    return 0
}

check_sysctls() {
    if [ -r /proc/sys/net/ipv4/ip_forward ]; then
        value=$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null)
        if [ "$value" != "1" ]; then
            log WARN "net.ipv4.ip_forward=$value; honk will try to set 1 (a vendor SELinux denial is non-fatal but can break replies)"
        fi
    fi
    if [ -r /proc/sys/net/ipv6/conf/all/forwarding ]; then
        value=$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null)
        [ "$value" = "1" ] || log WARN "net.ipv6.conf.all.forwarding=$value; IPv6 replies may fail"
    fi
    return 0
}

check_dns_redirection() {
    have iptables || return 0
    redirect=$(iptables -t nat -S OUTPUT 2>/dev/null | grep -E 'REDIRECT|DNAT' | head -n 3)
    if [ -n "$redirect" ]; then
        log WARN "nat OUTPUT has redirect/DNAT rules (OEM DNS interception?): $redirect"
    fi
    return 0
}

check_files() {
    [ -x "$HONK_BIN" ] || { log ERROR "honk-core is missing or not executable: $HONK_BIN"; return 1; }
    [ -r "$HONK_CONF" ] || { log ERROR "configuration is missing: $HONK_CONF"; return 1; }
    return 0
}

preflight() {
    mkdir -p "$HONK_RUN" 2>/dev/null
    log INFO "preflight: kernel=$(uname -r) device=$(getprop ro.product.device 2>/dev/null)"
    check_kernel || return 1
    check_btf || return 1
    check_files || return 1
    check_config_gz
    check_tools
    check_namespaces || return 1
    check_selinux
    check_sysctls
    check_dns_redirection
    if detect_vpn; then
        log WARN "a VPN-like interface currently owns traffic"
    fi
    iface=$(default_iface)
    if [ -z "$iface" ]; then
        log WARN "no IPv4 default route yet; honk will attach when one appears"
    else
        log INFO "default interface: $iface"
    fi
    log INFO "preflight complete"
    return 0
}
