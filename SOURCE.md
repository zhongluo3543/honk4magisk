# Source, build provenance, and GPL compliance

`honk4magisk` packages the upstream **daeuniverse/honk** proxy engine and adapts its runtime policy for Android.

## Exact upstream source

- Repository: https://github.com/daeuniverse/honk
- Source ref used by the current Android build: `40b1fad4c1d9b70487c99e23ad32b7216f59d62e`
- This is the upstream `main` HEAD reviewed on 2026-12-04, after `v0.1.0-beta.7`.
- Embedded dashboard: upstream-pinned **doona 0.1.0-rc.7**.
- License: GPL-3.0-only.

The Android build compiles the exact upstream source revision. It does not substitute the older `v0.1.0-beta.7` release binary and does not apply private patches to Honk's core.

## Build method

The GitHub Actions workflow follows the upstream release build path:

1. Build the target-independent eBPF object with the upstream-pinned nightly Rust toolchain and bpf-linker; verify its BTF section.
2. Build the ARM64 static musl core on a native ARM64 runner using upstream `ci/build-musl.sh` and its Alpine 3.24 builder.
3. Use the upstream full feature set: `ebpf,rprx,clash-api,native-ui`, with the stock system allocator. This includes Clash API, native API, embedded doona UI, and proxy protocol support.
4. Fetch the exact pinned doona release and validate its upstream checksums.
5. Package the resulting `aarch64-unknown-linux-musl` `honk-core` with the Magisk/KernelSU module and include the exact Honk and doona source archives.

The workflow records the resolved upstream commit and core SHA-256 in `build-info.json`. The source archives accompany the module artifact for GPL compliance.

## Android-side adaptations

No forked Honk core source patches are currently applied. Android-specific behavior lives in the module:

- Only start the transparent datapath when Android's effective default route resolves to `rmnet_dataN`; Wi-Fi and other interfaces stay direct.
- Poll and debounce mobile interface changes, then restart the datapath against the new cellular interface.
- Keep `nfqueue_enable: false` for Android GKI configurations without nftables.
- Preserve the Android socket mark `0x200000` so netd's low 16-bit network ID is not overwritten.
- Build and export an Android CA bundle for static musl subscription downloads.
- Leave Android Private DNS untouched (`HONK_MANAGE_PRIVATE_DNS=0`).
- Disable QUIC UDP GSO by default on Android (`HONK_QUIC_GSO=0`) until the device's cellular driver path is verified; this can be enabled explicitly after testing.

The upstream eBPF backend requires Linux 6.12+ and attaches its socket-identity cgroup programs. KernelSU/Magisk permissions, SELinux, cgroup attach compatibility, TCX/eBPF verifier behavior, IPv4/IPv6 and UDP must still be verified on the target phone.

## Reproducibility

The default workflow ref is the exact upstream commit above. A manual workflow dispatch may select another commit or ref; the workflow resolves it to a commit SHA and stores that SHA in the build metadata and source archive name.
