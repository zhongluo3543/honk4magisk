# Android 17 / PLZ110 适配说明

目标设备：OnePlus PLZ110，Android 17，arm64-v8a，Linux 6.12.69-android16，4 KiB pages，KernelSU 4.1.3，SELinux Enforcing。

当前核心基于官方 `daeuniverse/honk` 提交 `40b1fad4c1d9b70487c99e23ad32b7216f59d62e`，不是 beta.7 预编译包。构建流程复用上游 Alpine 3.24 musl builder、BPF nightly toolchain、bpf-linker 和 doona 0.1.0-rc.7 pin。

## Upstream changes included

- VMess UDP-over-TCP v2 (UoT v2), including shared associations in supported chains.
- IPv6 WebSocket URI/Host handling and certificate-name handling.
- ECH input validation, discovery, GREASE and subscription-import hardening.
- Hysteria2 UDP hot-path improvements, Salamander cipher and GSO/recvmmsg socket support.
- Runtime QUIC UDP GSO override via `HONK_QUIC_GSO=0|1`.
- Bootstrap DNS/cache hardening, Clash node-alive reporting, REALITY client version 1.8.2, and TLS pool CLOSE-WAIT liveness fixes.
- Updated Aya userspace/eBPF dependencies and current upstream release build pipeline.

## Android runtime policy

- The controller proxies only when Android's effective default route resolves to `rmnet_dataN`.
- Wi-Fi and all non-cellular interfaces remain direct. Interface changes are polled and debounced before restarting the engine.
- `nfqueue_enable: false`; Android GKI commonly lacks nftables/NFQUEUE.
- `so_mark_from_dae: 0x200000`; do not move the mark into Android netd's low 16-bit netId field.
- `HONK_MANAGE_PRIVATE_DNS=0`; the module does not change the system Private DNS setting.
- `HONK_QUIC_GSO=0` by default. Android cellular drivers vary in UDP segmentation support; leave it off until Hysteria2/TUIC/Juicity and other QUIC traffic are verified on-device. Set it to 1 only as an explicit performance experiment.
- The module assembles an Android CA bundle and exports `SSL_CERT_FILE` for static musl subscription downloads.
- The kernel baseline remains Linux 6.12+. No 6.6 legacy-kernel bypass is enabled.

## Important compatibility gates

The current upstream eBPF backend requires socket identity capture and attaches six cgroup socket/socket-address programs plus a TCP sock_ops child-proof program. This is not controlled by a module-only `HONK_SKIP_CGROUP` variable. Android netd may already own cgroup hooks, and SELinux may restrict attachment. If startup reports a cgroup attach conflict or permission denial, stop the module and collect diagnostics; do not assume that disabling a shell variable safely bypasses these required hooks.

The phone must also pass:

- Kernel BTF loading and eBPF verifier checks.
- TCX ingress/egress attach and cleanup.
- cgroup socket-identity and TCP child-proof attach.
- IPv4 and IPv6 transparent TCP/UDP traffic.
- QUIC/Hysteria2/TUIC/Juicity with GSO disabled.
- WebRTC/STUN and IPv6 leak checks.
- Wi-Fi ↔ cellular transitions and `rmnet_dataN` interface changes.
- SELinux Enforcing operation without broad permissive-mode changes.

## Diagnostics

Before starting:

```sh
uname -r
getenforce
getprop ro.product.device
settings get global private_dns_mode
```

After install:

```sh
su -c 'honk-ctl status'
su -c 'honk-ctl diag'
su -c 'honk-ctl log 200'
su -c 'dmesg | grep -i -E "bpf|verifier|honk" | tail -n 200'
su -c 'logcat -d -t 500 | grep -i -E "honk|avc: denied"'
```

If traffic is black-holed, immediately run `su -c 'honk-ctl stop'`. Keep Private DNS disabled manually if that is the desired Android setting; the module does not change it.

The target device has 4 KiB pages. A 16 KiB-page Android device may need a separately linked binary with a 16 KiB maximum page size.
