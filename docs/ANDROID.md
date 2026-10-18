# Android notes

This page records the Android-specific constraints behind the module. It is
not a promise that every device works; the 6.6 datapath is experimental.

## Why a patched honk is needed

Upstream honk requires Linux 6.12 for compiled routing. The gate is in
`crates/honk-core/src/ebpf/real/attach.rs` and is deliberate: compiled routing
publishes map-in-map generations, and userspace retires the previous maps
after the publication call returns. Linux 6.12's `maybe_wait_bpf_programs`
waits out non-sleepable TC readers before that return.

The 6.6.118 stable kernel used by this device has the relevant stable
backports: `maybe_wait_bpf_programs()` calls `synchronize_rcu()` for
`ARRAY_OF_MAPS`/`HASH_OF_MAPS` updates, and `bpf_map_put()` defers the free of
an inner map through `free_after_mult_rcu_gp`. The module therefore builds a
patched engine with `HONK_ALLOW_LEGACY_KERNEL=1`; without that variable the
upstream 6.12 check remains. This is an experiment, not a claim that all 6.6
kernels are safe. If the first device run shows verifier rejects, crashes, or
UaF symptoms, stop and use a 6.12+ device or a different datapath.

## 6.6 verifier stack accounting (the second real blocker)

The 6.12 gate is not only about map-in-map publication. On a real 6.6.87
kernel the stock object fails at `wan_egress_l2` and then `lan_ingress_l2`:

```text
combined stack size of 3 calls is 544. Too large
```

Linux 6.12's `round_up_stack_depth()` rounds a JIT program's frames to 16
bytes; 6.6 always rounds to 32 (interpreter granularity). A call path of
336 + 160 + 0 raw bytes is 544 on 6.6 and exactly 512 on 6.12. This is a
verifier accounting difference, not a larger BPF stack.

`scripts/patch-ebpf-stack.py` makes the object fit 6.6:

- a per-CPU `CONN_STATE_SCRATCH` map removes the 56-byte `ConnState` stack
  copy from `__mark_tcp_seen` / `__mark_udp_seen`;
- the LAN ingress helper is inlined into its TC entry so the extra 32-byte
  rounded wrapper frame disappears.

After both patches, the real x86_64 build loads and attaches all TC hooks on
kernel 6.6.87 (`eBPF loaded and attached`, `dae0peer_ingress`,
`tproxy_sk_lookup`, native API ready). TCP and UDP e2e both pass through the
datapath; `SIGKILL` leaves direct traffic working (TCX detach). The aarch64
build is the same object and code, but qemu-user cannot execute the `bpf()`
map syscall (it returns `ENOSYS`), so real aarch64 eBPF validation must happen
on the phone.

## bpf_redirect_peer and Android's kernel suffix

The first successful eBPF load logged:

```text
Kernel 6.6.0 does not support bpf_redirect_peer, disabled
```

The kernel is `6.6.118-android15-8-...`; the stock parser did
`"118-android15..." .parse::<u32>()`, which fails and defaults the patch to 0.
`bpf_redirect_peer` needs 6.6.40+, so the single most important TC redirect
optimization was silently off. `patch-honk.py` now takes the leading digits
before parsing; the next run must log `Kernel 6.6.118 supports ... enabling`.

The same run also logged `bpf_raw_tracepoint_open failed` / `UDP receive
trace unavailable`. That trace is an optimization for UDP reply original-dst,
not the TC redirect itself; it is a warning, and UDP must be judged by actual
traffic rather than this line.

## Geo assets

honk loads `geosite.dat` and `geoip.dat` from the data directory first. The
doona rules added on the phone referenced geo matchers, but the files were
absent:

```text
required geo asset not found ... asset="geosite.dat"
required geo asset not found ... asset="geoip.dat"
```

The module now installs `config.d/geodata.dae` with Loyalsoldier/jsDelivr
URLs and `honk-ctl fetch-geo` downloads the two files into
`/data/adb/honk` (about 28 MB), then restarts the engine. This is deliberately
a download rather than a zip payload; the assets change frequently and would
add ~28 MB to every module update.

## Own outbound sockets: skb->mark is not enough

The live device showed the engine loaded and attached, but its own DNS
queries and direct TCP dials timed out. The WAN egress program bypassed
control-plane sockets only when `skb->mark == dae_socket_mark`. Android does
not always mirror `SO_MARK` into `skb->mark` for locally generated TCP/UDP,
so honk's own marked sockets were redirected back into its own TPROXY
listener. The eBPF bypass now also calls
`bpf_sk_fullsock(skb->sk)->mark` (`bpf_sock_is_dae_socket`) **in
`do_tproxy_wan_egress` before TCP/UDP dispatch**. The first version put the
check only in `is_control_plane`, which the egress path never called; every
proxy node then looped into the daemon's own TPROXY listener, producing
21k-22k connections. Moving the check to the dispatch point fixed all nodes;
with fallback proxy, `curl https://www.baidu.com` returned 200,
`http://www.qq.com` 302, and `ss` showed only ~60 TCP sockets instead of a
storm.

## 6k connections, high CPU, restart loop

A live run after enabling honk showed 6k+ active connections, load ~15, and a
software restart. adb logs separated three causes:

1. **Nested watchers**: an old v0.1.3 watcher survived the module update and
   spawned a v0.1.6 watcher (`11753 -> 31673 -> 32289`). Both could start the
   engine. v0.1.7 prevents a watcher from spawning another watcher and the
   installer now stops with the *new* helper after copying it.
2. **Interface flapping**: `rmnet_data5 -> rmnet_data3` after ~30 s. The
   watcher restarted the engine, draining 39 connections each time. v0.1.7
   requires the new default interface to be stable for **60 s**, and stops
   the watcher after **3 consecutive start failures** instead of retrying
   forever.
3. **Dead QUIC proxy**: repeated
   `quinn_udp: sendmsg NetworkUnreachable ... destination 177.0.142.229:65535`
   and a `DrainTracker: waiting for 15428 connections`. The route fallback was
   `proxy`; every app connection was sent to an unreachable node, so app
   retries accumulated. This is configuration, not a datapath bug: remove/fix
   that QUIC node, or use `fallback: direct` until a node is healthy.

The v0.1.7 stop path writes `run/stopped`, uses `pgrep` to kill every
watcher and every honk-core instance, and waits for them; a watcher seeing the
flag exits. `start` clears it.

## Concurrent starts and WAN flapping

A live v0.1.3 log showed three watcher instances starting at once after a
network change:

```text
watcher started (PID 19759, wan=rmnet_data2)
watcher started (PID 27081, wan=rmnet_data4)
BPF_OBJ_PIN failed: Operation not permitted
mv: bad '/data/adb/honk/ca-certificates.crt.tmp': No such file or directory
```

The duplicate watchers came from `start_engine` starting a watcher while
`service.sh` and `restart` also started one. Two starts then raced on the
same dae0/BPF pins and on the CA temp file. Android also exposes
`rmnet_data1`, `2`, `4` within seconds during a mobile-data switch.

v0.1.4 serializes `start_engine` with `run/start.lock`, serializes the
watcher with `run/watch.lock`, uses a PID-unique CA temp file, and requires
the new default interface to stay stable for 30 seconds before restarting.
A start that loses the lock returns immediately instead of racing.

## Network switch

The second run's watcher did detect `wlan0 -> rmnet_data5`, restarted, and
rewrote `wan_interface`. To make a manual doona "reload" behave the same, the
engine records the active WAN in `run/wan`; `reload` compares `ip route get`
and restarts when it changed instead of sending SIGHUP. `start` now also
starts the watcher, so a manually launched engine is not left without network
change detection.

## The Linux-musl CA store (first real-device blocker)

The shipped binary is `aarch64-unknown-linux-musl`, so
`rustls-platform-verifier` takes the **Linux** path (`rustls-native-certs`
→ `openssl-probe`), not Android's conscrypt store. On the phone it found no
CA file and aborted before eBPF:

```text
ERROR honk_core::subscription::network: Subscription HTTP client creation failed
  error=unexpected error: No CA certificates were loaded from the system
ERROR honk_core: fatal error, shutting down: subscription network startup failed
```

Two independent fixes are shipped:

1. `honk-ctl start` builds `/data/adb/honk/ca-certificates.crt` from
   `/apex/com.android.conscrypt/cacerts`, `/system/etc/security/cacerts`, and
   `/data/misc/keychain/cacerts-added`, then exports `SSL_CERT_FILE` and
   `SSL_CERT_DIR` to the engine. `rustls-native-certs` checks
   `SSL_CERT_FILE` before its default paths.
2. `scripts/patch-honk.py` changes the subscription HTTP client to fall back
   to the same bundled `webpki-root-certs` database used by proxy TLS when the
   platform verifier fails. This was validated locally by pointing
   `SSL_CERT_FILE` at an empty file and `SSL_CERT_DIR` at an empty directory:
   the engine logged `platform CA store unavailable; using bundled webpki
   roots` and served `/api` normally.

## WAN selection: Android has no main-table default

The first device run showed the trap:

```text
preflight: default interface: rmnet_data2
ip rule: 31000: from all fwmark 0x0/0xffff iif lo lookup wlan0
ip route get 223.5.5.5: ... dev wlan0 table wlan0
```

The main table has no default route; Android's fwmark rules select the active
network (`wlan0`). honk's own `auto` used the main-table/`/proc/net/route`
view and attached to `rmnet_data2`, where app traffic does not go.

`honk-ctl` now resolves the interface with `ip route get 223.5.5.5` /
`8.8.8.8` / IPv6, rewrites `wan_interface` in `config.dae`, and the watcher
restarts the engine when the default interface changes. `HONK_WAN_AUTO=0`
disables the rewrite. The Android-shaped fwmark test remains valid: `0x200000`
has netId 0 and reaches the `lookup wlan0` rule; `0x100` is `ENETUNREACH`.

## Read-only `/` and the lock file

Android remounts rootfs read-only after `post-fs`, and `/run` is normally not
present. honk's singleton lock was hardcoded to `/run/honk-core.lock`. The
patch moves it to `/data/adb/honk/run/honk-core.lock`, which is on writable
userdata. The `reload` subcommand uses the same constant, so `honk-ctl reload`
works.

The `daens` network namespace itself is FD-owned; the `/var/run/netns/daens`
bind mount is only a debug-compatibility extra and fails harmlessly on
Android.

## cgroup programs and netd

`feat/native-api` builds attach six cgroup programs to the root cgroup2 for
cookie→PID mapping. Android's netd already owns cgroup2 BPF hooks, and attach
mode `Single` can collide. A comparable Android TC/eBPF module reports that
netd holds `cgroup/inet4_connect` and friends with **`flags=0` (not
MULTI)**, so no second program can attach at that cgroup; a cgroup-namespace
or child-cgroup workaround does not bypass the ancestor check either.

The module therefore sets `HONK_SKIP_CGROUP=1`, which skips the whole block.
Consequences:

- `pname(...)` routing is unavailable (the config does not use it).
- Control-plane packets are still recognized by their exact socket mark.
- No netd cgroup program is detached or replaced.

If you need `pname(...)`, unset `HONK_SKIP_CGROUP` and test whether the
device's cgroup2 root accepts a multi-attach; do not ship that change without
a log.

## Crash behavior: TCX, not legacy TC filters

Aya 0.14 attaches TC programs through **TCX links** on kernels >= 6.6. TCX
links are owned by the process and are torn down by the kernel when the
process exits, including `SIGKILL`/OOM. This is the same fail-open property a
comparable Android TC module had to add manually for legacy `cls_bpf`; with
TCX, a crashed engine must not leave a filter redirecting to a dead `dae0`.
The module's watcher still restarts the engine and cleans stale `dae0` on the
next start. This was validated locally: `SIGKILL` the engine, then the same
TCP client connected directly and received its response (`CRASH_TEST=1
scripts/run-e2e-direct-test.sh`). KernelSU on a comparable ColorOS 16 device
allowed `bpf()` with SELinux Enforcing, so `HONK_SET_PERMISSIVE=0` is the
default; enable it only after an actual `avc: denied { bpf }` in
`honk-ctl diag`.

## Socket fwmark

Android's `netd` uses the low 16 fwmark bits for the network ID. honk's default
`0x100` would be read as netId 256 and can make honk's own dials fail to select
the default network. The config uses `so_mark_from_dae: 0x200000` (bit 21,
outside netd's netId, explicit-selection, permission, billing, and vendor
fields). If a vendor ROM uses more bits, change this value and keep it unique.

This was validated locally under an Android-shaped rule set
(`fwmark 0x0/0xffff iif lo lookup main` + final `unreachable`):

```text
unmarked=True 0x100=False 0x200000=True
mark=256: [Errno 101] Network is unreachable
```

See `scripts/test-fwmark.sh`.

## NFQUEUE / nftables

Android GKI does not enable nftables. honk's held-first-packet UDP staging
owns an nftables table, so the config sets `nfqueue_enable: false`. WAN-only
host traffic uses the TC redirect + `sk_lookup`/TPROXY path and does not need
NFQUEUE.

## DNS

Android's resolver normally uses Private DNS (DoT) when available, which
bypasses transparent UDP/TCP 53. With `HONK_MANAGE_PRIVATE_DNS=1`, `honk-ctl
start` saves `settings get global private_dns_mode`, sets it to `off`, and
restores it on stop. Apps that hardcode DoH still bypass honk's DNS policy;
that is expected.

## VPN and hotspot

`wan_interface: auto` follows the IPv4 default route. When a VPN app owns the
default route through `tun*`/`ppp*`, proxying it again would be wrong, so the
watcher pauses honk. Hotspot/tethering clients are forwarded traffic; v1 does
not install `lan_interface` hooks, so they are not proxied.

IPv6 traffic on the same physical interface is proxied once the WAN hook is
attached. An IPv6-only network with no IPv4 default route leaves `auto`
unresolved; use an explicit `wan_interface` in that case.

## OEM firewalls, SELinux, page size

- Some OnePlus/ColorOS builds install `fw_INPUT`, `fw_OUTPUT` and
  `fw_OUTPUT_oplus_dns` filter chains. `HONK_FLUSH_OEM_FW=1` flushes only
  those known chains; the default is off.
- KernelSU's `su` domain must be allowed to load BPF, attach TC, create
  network namespaces and mount bpffs. `honk-ctl diag` records `getenforce`
  and the AVC lines it can see.
- The target kernel is `...-4k`; 16 KiB-page devices need a binary built with
  `-Wl,-z,max-page-size=16384` or the static musl binary may not execute.
