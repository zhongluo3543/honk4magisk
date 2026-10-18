#!/usr/bin/env python3
"""TCP server for the fwmark routing test."""

import socket
import sys

sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("10.98.0.1", 8081))
sock.listen(8)
sock.settimeout(20)
print("fwmark server ready", flush=True)
count = 0
try:
    while count < 3:
        conn, _addr = sock.accept()
        conn.sendall(b"OK")
        conn.close()
        count += 1
except Exception as error:  # noqa: BLE001
    print(f"server stopped: {error}", file=sys.stderr, flush=True)
finally:
    sock.close()
