#!/usr/bin/env python3
"""Shrink the eBPF TCP/UDP conntrack frames for the 6.6 verifier.

Linux 6.6 rounds every subprogram stack frame up to 32 bytes; 6.12 rounds a
JIT program to 16. The 6.6 verifier therefore rejects the stock WAN egress
program with "combined stack size of 3 calls is 544". Moving the ConnState
value to a per-CPU scratch map removes a 56-byte stack copy from
__mark_tcp_seen / __mark_udp_seen.
"""

from __future__ import annotations

import argparse
import pathlib
import sys

PATCHES = [
    (
        "add a per-CPU ConnState scratch map",
        "crates/honk-ebpf/src/maps.rs",
        """#[btf_map]
pub static CONN_STATE_OCCUPANCY: PerCpuArray<u64, 2> = PerCpuArray::new();
""",
        """#[btf_map]
pub static CONN_STATE_OCCUPANCY: PerCpuArray<u64, 2> = PerCpuArray::new();

/// Per-CPU scratch for building a ConnState without a stack copy. Linux 6.6
/// rounds each call frame to 32 bytes; keeping the value in the map leaves the
/// __mark_tcp_seen/__mark_udp_seen frames under the combined 512-byte limit.
#[btf_map]
pub static CONN_STATE_SCRATCH: PerCpuArray<ConnState, 1> = PerCpuArray::new();
""",
    ),
    (
        "import the ConnState scratch map",
        "crates/honk-ebpf/src/contrack.rs",
        """        BPF_STATS_MAP, CONN_STATE_MAP, CONN_STATE_OCCUPANCY, CONNTRACK_ARGS_MAP,
        UDP_DECISION_SEQUENCE, udp_decision_retiring,
""",
        """        BPF_STATS_MAP, CONN_STATE_MAP, CONN_STATE_OCCUPANCY, CONN_STATE_SCRATCH,
        CONNTRACK_ARGS_MAP, UDP_DECISION_SEQUENCE, udp_decision_retiring,
""",
    ),
    (
        "use scratch ConnState in the TCP conntrack core",
        "crates/honk-ebpf/src/contrack.rs",
        """    let mut new_state: ConnState = unsafe { core::mem::zeroed() };
""",
        """    let new_state = match unsafe { CONN_STATE_SCRATCH.get_ptr_mut(0) } {
        Some(ptr) => unsafe { &mut *ptr },
        None => return core::ptr::null_mut(),
    };
    unsafe { core::ptr::write_bytes(new_state, 0, 1) };
""",
    ),
    (
        "insert from the scratch reference",
        "crates/honk-ebpf/src/contrack.rs",
        """        let ret = CONN_STATE_MAP.insert(key, new_state, 0u64);
""",
        """        let ret = CONN_STATE_MAP.insert(key, &*new_state, 0u64);
""",
    ),
    (
        "inline the LAN ingress helper into its TC entry (removes a 32-byte 6.6 rounded frame)",
        "crates/honk-ebpf/src/ingress.rs",
        """// #[inline(never)]: shared by lan_ingress_l2/l3. 5-level call chain
// with 256B baseline stays under the 512B BPF stack limit.
#[inline(never)]
fn do_tproxy_lan_ingress(ctx: &TcContext, link_h_len: u32) -> Verdict {
""",
        """// Linux 6.6 rounds each call frame up to 32 bytes; keep the TC entry and
// this helper in one frame so the LAN ingress chain stays under 512 bytes.
#[inline(always)]
fn do_tproxy_lan_ingress(ctx: &TcContext, link_h_len: u32) -> Verdict {
""",
    ),
    (
        "bypass control-plane sockets even when Android leaves skb->mark zero",
        "crates/honk-ebpf/src/egress.rs",
        """    let param = PARAM.load();
    let mark = skb_mark(ctx);

    if param.dae_socket_mark != 0 && mark == param.dae_socket_mark {
        return true;
    }

    false
}
""",
        """    let param = PARAM.load();
    let mark = skb_mark(ctx);

    if param.dae_socket_mark != 0 && mark == param.dae_socket_mark {
        return true;
    }

    // SO_MARK is a socket property. Android does not always mirror it into
    // skb->mark for locally-generated TCP/UDP, so also inspect the socket;
    // otherwise honk's own direct/DNS/proxy dials get redirected back into
    // their own TPROXY listener and time out.
    let sk = unsafe { (*ctx.skb.skb).__bindgen_anon_2.sk }
        as *const aya_ebpf_bindings::bindings::bpf_sock;
    if crate::routing::bpf_sock_is_dae_socket(sk) {
        return true;
    }

    false
}
""",
    ),
    (
        "apply the socket bypass before the WAN egress TCP/UDP dispatch",
        "crates/honk-ebpf/src/egress.rs",
        """    // Global socket marks match exactly. Final userspace direct sockets carry
    // the same classified flag as native/NFQUEUE direct packets, independent
    // of cookie/PID availability. Pending queue tokens are never this bypass.
    let mark = skb_mark(ctx);
""",
        """    // Global socket marks match exactly. Final userspace direct sockets carry
    // the same classified flag as native/NFQUEUE direct packets, independent
    // of cookie/PID availability. Pending queue tokens are never this bypass.
    // Android may leave skb->mark zero; inspect the socket too.
    let sk = unsafe { (*ctx.skb.skb).__bindgen_anon_2.sk }
        as *const aya_ebpf_bindings::bindings::bpf_sock;
    if crate::routing::bpf_sock_is_dae_socket(sk) {
        return Err(TC_ACT_OK);
    }
    let mark = skb_mark(ctx);
""",
    ),
]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", required=True, type=pathlib.Path)
    args = parser.parse_args()
    failures = 0
    for index, (name, relative, old, new) in enumerate(PATCHES, start=1):
        path = args.src / relative
        if not path.is_file():
            print(f"[{index}] MISSING {relative}", file=sys.stderr)
            failures += 1
            continue
        text = path.read_text(encoding="utf-8")
        if new in text:
            print(f"[{index}] already applied: {name}")
            continue
        count = text.count(old)
        if count == 0:
            print(f"[{index}] PATTERN {name!r} not found in {relative}", file=sys.stderr)
            failures += 1
            continue
        if count > 1 and "scratch" not in name:
            print(
                f"[{index}] PATTERN {name!r} matched {count} times in {relative}",
                file=sys.stderr,
            )
            failures += 1
            continue
        path.write_text(text.replace(old, new), encoding="utf-8")
        print(f"[{index}] applied: {name}")
    if failures:
        return 1
    print("eBPF stack patches applied")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
