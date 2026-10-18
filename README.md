# honk4magisk

An experimental Magisk / KernelSU / APatch module that runs
[honk](https://github.com/daeuniverse/honk) as an **eBPF/TC transparent proxy
for all TCP/UDP flows originated by an Android phone**, with
[doona](https://github.com/Zakkaus/doona) as the dashboard.

> Status: experimental. The current target is an arm64 Android 15 device with
> kernel `6.6.118-android15-...-4k`. Upstream honk requires Linux 6.12+; this
> project patches the compiled-routing gate down to 6.6 and skips the cgroup
> capture that collides with Android's netd. Device logs are required to
> validate it.

See [README.zh.md](README.zh.md) for the full Chinese documentation.

## What it does

- WAN-only interception of the phone's own TCP/UDP traffic.
- TC redirect + `dae0`/`daens` + `sk_lookup`/TPROXY; no iptables TPROXY rules.
- Embedded doona at `http://127.0.0.1:9527/ui/`.
- Transparent DNS on 53/TCP+UDP, with Private DNS saved/restored.
- IPv4 and IPv6; VPN-aware pause; one-shot diagnostics.

## Install

1. Use the `build-module` GitHub Actions artifact (`honk4magisk`) or a release
   zip built from the patched source with the aarch64 binary and embedded
   doona. Flash it in KernelSU/Magisk/APatch, reboot.
2. `su -c 'honk-ctl start'`, then open `http://127.0.0.1:9527/ui/`.
3. Add a node in doona. All configuration (node, group, DNS, route, native
   API) lives in the single `/data/adb/honk/config.dae`; there is no
   `config.d/` directory. The package ships no nodes.

Runtime files live in `/data/adb/honk`. See [docs/ANDROID.md](docs/ANDROID.md)
for the 6.6 rationale, fwmark, cgroup, DNS and SELinux notes, and
[docs/TESTING.md](docs/TESTING.md) for the device test plan.

## Build

GitHub Actions -> `build-module` -> Run workflow. It downloads the pinned
Glassyiris/honk native-api tag, applies
[`scripts/patch-honk.py`](scripts/patch-honk.py), builds an aarch64 musl-stock
binary, and packages the module plus the patched source.

## License

GPL-3.0-only. honk and doona are GPL-3.0-only; see [SOURCE.md](SOURCE.md).
doona's duplicate GPL text and bundled third-party notices are consolidated in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md); the project license is
[LICENSE](LICENSE).
