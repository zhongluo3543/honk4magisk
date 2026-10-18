# Source, patches, and GPL compliance

`honk4magisk` is a packaging and Android adaptation project. The proxy engine
is **honk**, licensed **GPL-3.0-only**:

- Upstream project: https://github.com/daeuniverse/honk
- Build source used here: **Glassyiris/honk**, branch `feat/native-api`
- Pinned tag: `debug.2026.10.15.native-api.1`
- Pinned source archive:
  `https://github.com/Glassyiris/honk/archive/refs/tags/debug.2026.10.15.native-api.1.tar.gz`
- The tag embeds **doona** `0.1.0-beta.20`, also GPL-3.0-only:
  https://github.com/Zakkaus/doona

The pinned upstream tag is not a plain daeuniverse/honk release: it adds the
native API and embedded doona that the dashboard needs. The module's CI
downloads that exact tag and applies the patches in
[`scripts/patch-honk.py`](scripts/patch-honk.py):

1. Allow kernels >= 6.6.0 when `HONK_ALLOW_LEGACY_KERNEL` is set, while
   keeping the upstream 6.12 default.
2. Move the singleton lock from `/run/honk-core.lock` to
   `/data/adb/honk/run/honk-core.lock`, because Android remounts `/` read-only
   and has no writable `/run`.
3. Make the cgroup cookie→PID programs optional through
   `HONK_SKIP_CGROUP`, because Android's netd owns the shared cgroup2 hooks.
   This disables `pname(...)` routing only.
4. Downgrade a refused `net.ipv4.ip_forward` sysctl write from fatal to a
   warning so a vendor SELinux policy cannot abort startup.
5. Shrink the eBPF datapath stack frames for Linux 6.6
   ([`scripts/patch-ebpf-stack.py`](scripts/patch-ebpf-stack.py)): 6.6 rounds
   every subprogram frame up to 32 bytes, while 6.12 rounds a JIT program to
   16. The stock object rejects with `combined stack size of 3 calls is 544`.
   The patch moves the conntrack `ConnState` to a per-CPU scratch map and
   inlines the LAN ingress helper into its TC entry.
6. Bypass honk's own control-plane sockets in the WAN egress program by
   checking `bpf_sk_fullsock(sk)->mark`, not only `skb->mark`. On Android the
   kernel does not always mirror `SO_MARK` into `skb->mark` for locally
   generated TCP/UDP, so the daemon's own direct/DNS/proxy dials were
   redirected back into its TPROXY listener. The check must live in
   `do_tproxy_wan_egress` before TCP/UDP dispatch; putting it only in the
   (unused) `is_control_plane` helper left proxy sockets looping. This was
   the cause of the 22k-connection infinite redirect across all nodes.
7. Fall back to the bundled `webpki-root-certs` database when
   `rustls-platform-verifier` finds no platform CA store. This is required on
   Android because the shipped binary is `aarch64-unknown-linux-musl`, so the
   verifier looks for Linux CA paths and aborts startup with `No CA
   certificates were loaded from the system` before eBPF is loaded. The
   module also builds an Android CA bundle and exports `SSL_CERT_FILE`.
8. Parse the patch component of Android's `6.6.118-android15-8-...` kernel
   release with leading digits only. The stock parser failed on the suffix and
   reported `6.6.0`, which disabled the backported `bpf_redirect_peer` path.
   With the fix the engine logs `Kernel 6.6.118 supports ... enabling`.

The build uses:

```text
--no-default-features
--features clash-api,ebpf,rprx,native-ui
```

The release artifact includes `honk-core` and a patched source archive. If you
redistribute the module zip, publish the corresponding patched source
(`honk-source-<tag>-android.tar.gz`) and this file with it.

Upstream source is not vendored in this repository. The build helper clones
the pinned tag into a temporary work tree, applies the patches above, and
packages only the resulting `honk-core` plus the module files. The linked
upstream repositories are references, not local source folders.
