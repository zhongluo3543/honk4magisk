#!/usr/bin/env python3
"""UDP client for the host-netns transparent-proxy e2e test."""

import socket
import sys

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.settimeout(15)
try:
    sock.sendto(b"ping", ("203.0.113.1", 8082))
    data, addr = sock.recvfrom(2048)
except Exception as error:  # noqa: BLE001
    print(f"client error: {error}", file=sys.stderr)
    sys.exit(1)
finally:
    sock.close()

print(f"received {data!r} from {addr}")
if data != b"pong":
    sys.exit(1)
