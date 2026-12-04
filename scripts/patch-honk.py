#!/usr/bin/env python3
"""Small, source-asserted Android 17 adaptations for the pinned upstream Honk core."""
from __future__ import annotations
import argparse, pathlib, sys

PATCHES = [
 ("store instance lock in writable Honk runtime directory",
  "crates/honk-core/src/lib.rs",
  'const INSTANCE_LOCK_PATH: &str = "/run/honk-core.lock";\n',
  'const INSTANCE_LOCK_PATH: &str = "/data/adb/honk/run/honk-core.lock";\n'),
 ("parse Android kernel patch level before vendor suffix",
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
"""),
]

def main() -> int:
    ap=argparse.ArgumentParser()
    ap.add_argument("--src",required=True,type=pathlib.Path)
    ap.add_argument("--check",action="store_true")
    a=ap.parse_args()
    failures=0
    for i,(name,rel,old,new) in enumerate(PATCHES,1):
        p=a.src/rel
        if not p.is_file():
            print(f"[{i}] missing {rel}",file=sys.stderr); failures+=1; continue
        s=p.read_text()
        if new in s:
            print(f"[{i}] already applied: {name}"); continue
        n=s.count(old)
        if n!=1:
            print(f"[{i}] expected one match for {name}, found {n}",file=sys.stderr); failures+=1; continue
        if not a.check: p.write_text(s.replace(old,new))
        print(f"[{i}] {'would apply' if a.check else 'applied'}: {name}")
    if failures: return 1
    print("Android 17 patches verified")
    return 0
if __name__=="__main__": raise SystemExit(main())
