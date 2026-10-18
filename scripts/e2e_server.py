#!/usr/bin/env python3
"""Tiny TCP server used by the host-netns transparent-proxy e2e test."""

import socket
import sys

HOST = "203.0.113.1"
PORT = 8080

sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind((HOST, PORT))
sock.listen(4)
print(f"listening on {HOST}:{PORT}", flush=True)
sock.settimeout(30)
try:
    conn, addr = sock.accept()
    print(f"accepted {addr}", flush=True)
    conn.settimeout(10)
    conn.recv(4096)
    conn.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: 2\r\n\r\nOK")
    conn.close()
except Exception as error:  # noqa: BLE001
    print(f"server error: {error}", file=sys.stderr, flush=True)
    sys.exit(1)
finally:
    sock.close()
