# AGENTS.md

## Project

`honk4magisk` packages the upstream [honk](https://github.com/Glassyiris/honk)
eBPF transparent proxy as a KernelSU/Magisk module for Android. It is a
module and patch layer, not a vendored fork of honk: upstream source lives
outside this repository and is fetched/built by `scripts/build-wsl.sh`.

The module intercepts the phone's own WAN TCP/UDP, supports IPv4/IPv6, DNS
takeover, Private DNS pause/restore, VPN pause, doona's native UI, and bundled
or online geo assets. Hotspot/tethering clients are intentionally out of
scope.

## Repository layout

```text
AGENTS.md                  this file
README.md / README.zh.md   user docs (English / Chinese)
LICENSE                    GPL-3.0
THIRD-PARTY-NOTICES.md     bundled doona/UI notices and third-party licenses
SOURCE.md                  upstream source, patch list and build provenance
module/                    files copied into the Magisk/KernelSU zip
  config/config.dae        single runtime config (no config.d/)
  config/honk.conf         module switches
  scripts/                 common.sh, honk-ctl, preflight.sh
  webroot/                 KernelSU WebUI (webui/ alias generated at package time)
  customize.sh, service.sh, action.sh, uninstall.sh, module.prop
scripts/                   build, package, patch and test tooling
docs/                      Android notes, plan and test evidence
.github/workflows/         CI packaging
```

There is no `config.d/` directory. `node`, `group`, `dns`, `route`, `assets`
and `experimental` all live in `module/config/config.dae` because doona reads
and writes that file. Do not reintroduce includes under `config.d/`.

## Build

Prerequisites: Linux/WSL with Rust, `cargo`, a C compiler, `cmake`, `libclang`,
`aarch64-linux-musl` toolchain, and a clone of upstream honk. The helper is
parameterized:

```bash
./scripts/build-wsl.sh /path/to/honk4magisk
```

The script clones/uses upstream, applies `scripts/patch-honk.py` and
`scripts/patch-ebpf-stack.py`, builds the eBPF object, doona, the aarch64
static `honk-core`, and packages the module.

Packaging without rebuilding:

```bash
python scripts/package.py --binary module/bin/honk-core --require-binary
```

The binary and `dist/*.zip` are gitignored; do not commit generated binaries,
device logs, state databases, or zips.

## Tests

Run the checks relevant to the files you touched:

```bash
sh -n module/scripts/common.sh module/scripts/honk-ctl module/service.sh \
      module/action.sh module/customize.sh
node --check module/webroot/app.js
python -m py_compile scripts/*.py
sh scripts/test-honk-ctl-fake.sh
sh scripts/test-honk-ctl-real.sh /path/to/x86/honk-core /path/to/honk4magisk
```

eBPF/datapath changes additionally need:

```bash
scripts/run-e2e-direct-test.sh /path/to/honk-core /path/to/honk4magisk
scripts/run-e2e-udp-test.sh    /path/to/honk-core /path/to/honk4magisk
```

Real eBPF must be tested on the phone. qemu cannot execute `bpf()` map
creation (`ENOSYS`); a mock-eBPF smoke test only proves config parsing and the
userspace control plane.

Device smoke test (root shell):

```bash
/data/adb/honk/scripts/honk-ctl status
/data/adb/honk/scripts/honk-ctl start
/data/adb/honk/scripts/honk-ctl stop
```

Do not claim a device test passed unless you actually ran it and checked both
process state and a real request (`curl` or equivalent). `bpf_raw_tracepoint_open`
is known to fail on the target 6.6 kernel; UDP trace exhaustion is a warning,
not a reason to skip TCP/DNS checks.

## Android runtime contract

- Target: arm64, 4K pages, Android 15/16, KernelSU or Magisk, SELinux
  Enforcing. The validated kernel is `6.6.118-android15...`.
- Upstream honk normally gates compiled routing on Linux 6.12. The patched
  build allows the validated 6.6 kernel through `HONK_ALLOW_LEGACY_KERNEL`.
  Do not silently lower the gate for unknown kernels.
- Android has no nftables/NFQUEUE path here; the datapath uses TC/TCX redirect,
  `dae0`/`daens`, and `sk_lookup`/TPROXY.
- `netd` owns cgroup socket identity; the module sets `HONK_SKIP_CGROUP=1`.
  Process-name routing may be unavailable.
- Low 16 fwmark bits are netId on Android. The default bypass mark is
  `0x200000` (`global.so_mark_from_dae`).
- Private DNS is disabled while running and restored from the saved state.
  `HONK_PAUSE_ON_VPN=1` pauses on a VPN default route.
- The WebUI shell does not reliably inherit `/data/adb/ksu/bin` or `/system/bin`;
  always invoke `/data/adb/honk/scripts/honk-ctl` by absolute path and prepend
  the known PATH in shell helpers.

## Control-plane rules

- `start_engine` is serialized by `run/start.lock`.
- `watch_engine` is serialized by `run/watch.lock`; a watcher must never spawn
  another watcher (`HONK_WATCH_LOOP=1` guard).
- Manual `stop` writes `run/stopped`, kills every watcher and every
  `honk-core`, and waits for exit. `start` removes the flag. A watcher seeing
  the flag exits; do not make stop dependent on a single PID file.
- WAN interface changes require 60s of stability before restart. Repeated
  start failures stop the watcher after three attempts.
- A stop must leave no `honk-core` or `honk-ctl watch` process. After changing
  these scripts, test start/stop on device, not only in a fake environment.

## eBPF patch rules

- Never hand-edit a built binary. Patches belong in
  `scripts/patch-honk.py` / `scripts/patch-ebpf-stack.py` and are applied by
  `scripts/build-wsl.sh` and CI.
- The 6.6 verifier rounds each subprogram frame to 32 bytes; keep the
  `wan_egress_l2`/`lan_ingress_l2` stack patches.
- Control-plane sockets must be bypassed in `do_tproxy_wan_egress` before the
  TCP/UDP dispatch by checking both `skb->mark` and
  `bpf_sk_fullsock(skb->sk)->mark`. Putting the check only in the unused
  `is_control_plane` helper causes every proxy node to loop (22k-connection
  storms).
- Preserve `bpf_redirect_peer` support for Android's
  `6.6.118-android15...` kernel suffix; the parser must handle a leading digit.
- After changing eBPF, rebuild both x86 and aarch64 binaries and run the x86
  e2e tests plus a real-device start.

## Configuration

- `module/config/config.dae` is the only default config. It contains no
  preset nodes or credentials; only empty `node {}` / `group { proxy {} }`
  anchors. Do not add a node/share-link to the repository or CI artifact.
- The default route in the package uses `fallback: proxy`; a fresh install
  needs a node added through doona. `HONK_SELF_TEST=0` is intentional so the
  engine and doona can start before nodes exist.
- `HONK_WAN_AUTO=1` rewrites `wan_interface` from `ip route get`; preserve it.
- Geo rules need `/data/adb/honk/geosite.dat` and `geoip.dat`; use
  `honk-ctl fetch-geo` or the WebUI button.
- If a change affects the documented config, update `README.md`,
  `README.zh.md`, and `module/config/config.dae` together.

## Security and release

- **Never commit** node links, subscription URLs, UUIDs/passwords, doona
  credentials, `state/honk.db*`, `build/device-*.dae`, `build/config.*.dae`,
  device logs, or any packaged zip containing those.
- `build/`, `dist/`, `module/bin/honk-core`, and `*.zip` are gitignored.
- The packaged module must not contain a real `node`/`subscription` block.
  Release notes should state this explicitly.
- Bump `module.prop` version/versionCode for behavior or packaging changes;
  rebuild the zip, record the zip and binary SHA-256, and verify the zip has
  no `config.d/` directory and no node credentials.
- CI applies the same patch scripts as `scripts/build-wsl.sh`; do not rely on
  local uncommitted patches.

## Style

- Shell is POSIX `sh` (Android toybox), not bash. Avoid bash-only syntax in
  `module/` scripts.
- Comments explain why/invariants, not what the next line does. Keep stale
  comments out of the tree.
- Use absolute paths under `/data/adb/honk`; never assume the manager's cwd.
- Commits: `type(scope): short imperative line` (`feat|fix|refactor|perf|test|docs|style|build`).
- PR notes: `## Problem`, `## How I fixed it`, `## Verified`, in that order.
- Only list tests that actually ran; a skipped/unavailable gate is not a pass.
- Read the full path before calling something a bug: check the caller, the
  consumer, and the upstream behavior that clamps it.

## References

- Upstream honk and its AGENTS.md: https://github.com/Glassyiris/honk
- doona/upstream UI: https://github.com/Glassyiris/doona
- KernelSU WebUI API: https://kernelsu.org/guide/module-webui.html
- Source/patch provenance: [SOURCE.md](SOURCE.md)
- Device evidence: [docs/ANDROID.md](docs/ANDROID.md)
- Test plan: [docs/TESTING.md](docs/TESTING.md)
