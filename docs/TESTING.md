# Device test plan

The goal of the first round is to answer one question: **does the patched
compiled-routing datapath load and carry traffic on this 6.6.118 kernel?**
Do not add subscriptions or complex rules before that is proven.

## 0. Before flashing

Record:

```sh
uname -r
getenforce
getprop ro.build.version.release
getprop ro.product.device
settings get global private_dns_mode
```

Keep a second management path (ADB or a terminal app) available.

## 1. Install and capture startup

After flashing the zip and rebooting:

```sh
su -c 'honk-ctl start'
su -c 'honk-ctl status'
su -c 'honk-ctl diag'
```

Send `/data/adb/honk/run/diag.txt`. It contains kernel/BTF/cgroup/tc/iptables
output and log tails; it intentionally does **not** dump node credentials.

If `start` fails, also send:

```sh
su -c 'honk-ctl log 300'
su -c 'dmesg | grep -i -E "bpf|verifier|honk" | tail -n 200'
su -c 'logcat -d -t 500 | grep -i -E "honk|avc: denied"'
```

**Success markers in `honk.log`**: `eBPF loaded and attached`,
`dae0 programs attached`, `tproxy_sk_lookup attached`, `Router ready`, and
`honk-core is running.` The first startup is the go/no-go point.

**First device run (2026-10-18) found two pre-eBPF blockers**, both fixed in
this build: (1) `No CA certificates were loaded from the system` because the
Linux-musl binary has no Android platform cert store; (2) `auto` resolved
`rmnet_data2` while Android's real default was `wlan0`. The new build logs
`CA bundle ready` or `using bundled webpki roots`, and
`wan_interface set to wlan0`. If the next run stops again, send the new
`honk.log` plus `diag.txt`; the first line after `Loading real eBPF` is the
next decision point.

Local build evidence: the same patched source loaded the real eBPF datapath on
a WSL 6.6.87 kernel (x86_64) and completed a TCP direct end-to-end test. The
aarch64 binary is built; qemu-user cannot execute the `bpf()` map syscall, so
the aarch64 datapath must be verified on the phone.

## 2. Prove the datapath with direct

- Open `http://127.0.0.1:9527/ui/`; create the administrator.
- Keep `fallback: direct` for now.
- Check that a browser, an app and `ping` still work.
- If the API is up but traffic is black-holed, stop immediately:
  `su -c 'honk-ctl stop'` and send logs.

## 3. Add one node

- Add one node in doona, or edit `config.d/node.dae`.
- Create a group in doona (or `config.d/route.dae`), then change
  `fallback: direct` to the group.
- Save/reload and check the engine's `applied`/`rejected` line.
- Test: HTTP, HTTPS, a UDP/QUIC app if the protocol supports UDP, and IPv6 if
  the network has it.
- Check `honk-ctl status` and `honk-ctl log 200`.

## 4. DNS / Private DNS

- `settings get global private_dns_mode` while honk runs should be `off`.
- Resolve a few domains; if they fail, try `HONK_MANAGE_PRIVATE_DNS=0` and
  report the difference.
- `honk-ctl stop` should restore the previous mode.

## 5. VPN / network switching

- Turn Wi-Fi off/on, mobile data off/on.
- Start a VPN app; honk should pause. Stop the VPN; honk should resume.
- Check the watcher: `su -c 'cat /data/adb/honk/run/watch.pid'`.

## 6. Rollback

```sh
su -c 'honk-ctl stop'
```

If the phone has no network after boot, use ADB/terminal to stop honk, or
disable the module in the manager and reboot. `/data/adb/honk` is preserved.

## What to send back

1. `uname -r`, device model, Android version, root manager + version.
2. `diag.txt` (first start).
3. `honk.log` + `service.log` if the API did not come up.
4. The exact step that failed (start, doona, direct traffic, proxied traffic,
   DNS, IPv6, VPN).
5. Whether `honk-ctl stop` restores network and Private DNS.

Do not paste node credentials or subscription URLs. Redact them if you send a
config.
