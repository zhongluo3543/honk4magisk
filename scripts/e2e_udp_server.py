#!/usr/bin/env python3
"""UDP server for the host-netns transparent-proxy e2e test."""

import socket
import sys

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("203.0.113.1", 8082))
sock.settimeout(20)
print("listening on 203.0.113.1:8082/udp", flush=True)
try:
    data, addr = sock.recvfrom(2048)
    print(f"received {data!r} from {addr}", flush=True)
    sock.sendto(b"pong", addr)
except Exception as error:  # noqa: BLE001
    print(f"server error: {error}", file=sys.stderr, flush=True)
    sys.exit(1)
finally:
    sock.close()
