#!/usr/bin/env python3
"""Check that 0x200000 matches Android's netId rules and 0x100 does not."""

import socket
import sys

HOST = "10.98.0.1"
PORT = 8081
SO_MARK = 36


def attempt(mark: int | None) -> bool:
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.settimeout(3)
    try:
        if mark is not None:
            sock.setsockopt(socket.SOL_SOCKET, SO_MARK, mark)
        sock.connect((HOST, PORT))
        return sock.recv(16) == b"OK"
    except OSError as error:
        print(f"mark={mark!r}: {error}", file=sys.stderr)
        return False
    finally:
        sock.close()


plain = attempt(None)
bad = attempt(0x100)
good = attempt(0x200000)
print(f"unmarked={plain} 0x100={bad} 0x200000={good}")
if not plain or bad or not good:
    sys.exit(1)
print("fwmark routing test passed")
