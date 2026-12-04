# PLZ110 Android 17 device test plan

Target: Android 17, Linux 6.12.69-android16, arm64-v8a, KernelSU 4.1.3, SELinux Enforcing. The current module builds the upstream Honk source commit `40b1fad4c1d9b70487c99e23ad32b7216f59d62e`.

The GitHub Actions success proves that the upstream eBPF object and ARM64 musl core compile and package. It does not prove that the phone's vendor kernel, netd cgroup hooks, SELinux policy or cellular driver accepts the datapath.

## 1. Before flashing

```sh
uname -r
getenforce
getprop ro.build.version.release
getprop ro.product.device
settings get global private_dns_mode
```

Keep ADB or a root terminal available for rollback.

## 2. Startup and diagnostics

After flashing and rebooting:

```sh
su -c 'honk-ctl status'
su -c 'honk-ctl diag'
su -c 'honk-ctl log 200'
```

Success should include eBPF loaded/attached, TC hooks attached, native API ready and the engine running. A cgroup socket identity or TCP sock_ops attach error is a startup blocker; collect `diag.txt`, `service.log`, `honk.log`, AVC messages and relevant dmesg lines.

## 3. Cellular-only policy

1. Turn Wi-Fi off and mobile data on; confirm active WAN is `rmnet_dataN` and Honk starts.
2. Turn Wi-Fi on; confirm the controller stops the datapath and Wi-Fi traffic stays direct.
3. Turn Wi-Fi off again; confirm Honk resumes on the current `rmnet_dataN`.
4. Toggle mobile data and verify interface changes (for example rmnet_data3 → rmnet_data4) are detected without leaving stale hooks.
5. Confirm VPN default routes pause the engine.

## 4. Traffic matrix

With one known-good proxy node and a controlled route policy, test:

- IPv4 TCP: HTTP and HTTPS.
- IPv4 UDP: DNS and a UDP-capable proxy protocol.
- IPv6 TCP and UDP on a network with IPv6.
- QUIC: Hysteria2, TUIC or Juicity.
- VMess UoT v2 only with a compatible server.
- WebSocket over IPv4 and IPv6.
- WebRTC/STUN in the browser; compare public IPv4/IPv6 candidates with proxy egress.
- DNS behavior and apps using hard-coded DoH.

Android QUIC UDP GSO is disabled by default. Keep it disabled during baseline testing. Only set `HONK_QUIC_GSO=1` after baseline tests pass, then compare stability and throughput.

## 5. Private DNS and rollback

The module must leave Android Private DNS unchanged. Verify before and after install/start/stop:

```sh
settings get global private_dns_mode
su -c 'honk-ctl stop'
```

If traffic fails, stop the engine immediately. If necessary disable the module in KernelSU/Magisk and reboot. The persistent configuration and logs remain under `/data/adb/honk`.

## 6. What to report

Send the kernel/build/root-manager details, `/data/adb/honk/run/diag.txt`, service/core logs, AVC denials and the exact test that failed. Redact node credentials and subscription URLs.
