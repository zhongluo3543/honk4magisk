#!/usr/bin/env python3
"""Tiny TCP client used by the host-netns transparent-proxy e2e test."""

import socket
import sys

HOST = "203.0.113.1"
PORT = 8080

try:
    sock = socket.create_connection((HOST, PORT), timeout=15)
    sock.sendall(b"GET / HTTP/1.0\r\nHost: example.test\r\n\r\n")
    data = b""
    while True:
        chunk = sock.recv(4096)
        if not chunk:
            break
        data += chunk
    sock.close()
except Exception as error:  # noqa: BLE001
    print(f"client error: {error}", file=sys.stderr)
    sys.exit(1)

text = data.decode("latin-1", "replace")
print(text.strip())
if "OK" not in text:
    sys.exit(1)
