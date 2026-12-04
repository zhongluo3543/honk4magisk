#!/usr/bin/env python3
"""Apply the minimal Android/6.6 compatibility patches to a honk source tree.

The pinned upstream tag is Glassyiris/honk ``debug.2026.10.15.native-api.1``
(``feat/native-api`` builds with the native API and embedded doona).  Each
patch asserts its exact source text once, so an upstream change fails the
build instead of silently producing an unpatched engine.
"""

from __future__ import annotations

import argparse
import pathlib
import sys

PATCHES = [
    (
        "allow legacy 6.6 kernels behind an explicit environment switch",
        "crates/honk-core/src/ebpf/real/attach.rs",
        """        let version =
            kernel_version().ok_or_else(|| anyhow::anyhow!("cannot determine kernel version"))?;
        anyhow::ensure!(
            version >= (6, 12, 0),
            "compiled routing requires Linux 6.12 or newer (running {}.{}.{})",
            version.0,
            version.1,
            version.2
        );
""",
        """        let version =
            kernel_version().ok_or_else(|| anyhow::anyhow!("cannot determine kernel version"))?;
        let min_version = if std::env::var("HONK_ALLOW_LEGACY_KERNEL").map(|v| v == "1").unwrap_or(false) {
            (6, 6, 0)
        } else {
            (6, 12, 0)
        };
        anyhow::ensure!(
            version >= min_version,
            "compiled routing requires Linux {}.{}.{} or newer (running {}.{}.{})",
            min_version.0,
            min_version.1,
            min_version.2,
            version.0,
            version.1,
            version.2
        );
""",
    ),
    (
        "move the instance lock below /data/adb (Android rootfs is read-only)",
        "crates/honk-core/src/lib.rs",
        'const INSTANCE_LOCK_PATH: &str = "/run/honk-core.lock";\n',
        'const INSTANCE_LOCK_PATH: &str = "/data/adb/honk/run/honk-core.lock";\n',
    ),
    (
        "make cgroup cookie capture optional (Android netd owns the shared cgroup2 hooks)",
        "crates/honk-core/src/ebpf/real/attach.rs",
        """        match detect_cgroup_path() {
            Ok(cgroup_path) => {
""",
        """        let skip_cgroup = std::env::var_os("HONK_SKIP_CGROUP").is_some();
        match detect_cgroup_path() {
            Ok(cgroup_path) if !skip_cgroup => {
""",
    ),
    (
        "add the skipped-cgroup match arm",
        "crates/honk-core/src/ebpf/real/attach.rs",
        """            Err(e) => {
                warn!("cgroup2 not available; pname routing disabled: {}", e);
            }
""",
        """            Ok(_) => {
                warn!(
                    "HONK_SKIP_CGROUP set; cgroup socket identity capture disabled (pname routing unavailable)"
                );
            }
            Err(e) => {
                warn!("cgroup2 not available; pname routing disabled: {}", e);
            }
""",
    ),
    (
        "do not abort when Android refuses the forwarding sysctl",
        "crates/honk-core/src/lib.rs",
        """    set_sysctl("net.ipv4.ip_forward", "1")
        .map_err(|e| anyhow::anyhow!("enable net.ipv4.ip_forward: {e}"))?;
""",
        """    if let Err(e) = set_sysctl("net.ipv4.ip_forward", "1") {
        warn!("enable net.ipv4.ip_forward failed: {e}");
    }
""",
    ),
    (
        "fall back to bundled webpki roots when the Linux-musl platform store is empty",
        "crates/honk-core/src/marked_http.rs",
        """        let mut config = rustls::ClientConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()?
            .with_platform_verifier()?
            .with_no_client_auth();
        config.alpn_protocols.push(b"http/1.1".to_vec());
""",
        """        let builder = rustls::ClientConfig::builder_with_provider(provider.clone())
            .with_safe_default_protocol_versions()?;
        let mut config = match builder.with_platform_verifier() {
            Ok(builder) => builder.with_no_client_auth(),
            Err(error) => {
                // Android's Linux-musl build has no platform CA store. Use the
                // same bundled roots as the proxy TLS path instead of aborting
                // the whole engine before eBPF is even loaded.
                tracing::warn!(%error, "platform CA store unavailable; using bundled webpki roots");
                let mut roots = rustls::RootCertStore::empty();
                for der in webpki_root_certs::TLS_SERVER_ROOT_CERTS {
                    let cert = rustls::pki_types::CertificateDer::from(der.as_ref());
                    let _ = roots.add(cert);
                }
                rustls::ClientConfig::builder_with_provider(provider)
                    .with_safe_default_protocol_versions()?
                    .with_root_certificates(roots)
                    .with_no_client_auth()
            }
        };
        config.alpn_protocols.push(b"http/1.1".to_vec());
""",
    ),
    (
        "link the bundled root database into honk-core",
        "crates/honk-core/Cargo.toml",
        """rustls-platform-verifier.workspace = true
""",
        """rustls-platform-verifier.workspace = true
webpki-root-certs.workspace = true
""",
    ),
    (
        "parse Android's 6.6.118-android15 patch suffix for bpf_redirect_peer",
        "crates/honk-core/src/ebpf/real/mod.rs",
        """        let patch = parts
            .get(2)
            .and_then(|s| s.parse::<u32>().ok())
            .unwrap_or(0);
""",
        """        let patch = parts
            .get(2)
            .and_then(|s| s.split(|c: char| !c.is_ascii_digit()).next())
            .and_then(|s| s.parse::<u32>().ok())
            .unwrap_or(0);
""",
    ),
]


def apply(src: pathlib.Path, check: bool) -> int:
    failures = 0
    for index, (name, relative, old, new) in enumerate(PATCHES, start=1):
        path = src / relative
        if not path.is_file():
            print(f"[{index}] MISSING {relative}", file=sys.stderr)
            failures += 1
            continue
        text = path.read_text(encoding="utf-8")
        if new in text:
            print(f"[{index}] already applied: {name}")
            continue
        count = text.count(old)
        if count != 1:
            print(
                f"[{index}] PATTERN {name!r} matched {count} times in {relative}",
                file=sys.stderr,
            )
            failures += 1
            continue
        if not check:
            path.write_text(text.replace(old, new), encoding="utf-8")
        print(f"[{index}] {'would apply' if check else 'applied'}: {name}")

    if failures:
        print(f"{failures} patch(es) failed; refusing to build", file=sys.stderr)
        return 1
    print(f"all {len(PATCHES)} Android/6.6 patches {'verified' if check else 'applied'}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", required=True, type=pathlib.Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if not (args.src / "crates" / "honk-core" / "src").is_dir():
        print(f"{args.src} does not look like a honk source tree", file=sys.stderr)
        return 1
    return apply(args.src, args.check)


if __name__ == "__main__":
    raise SystemExit(main())
