#!/usr/bin/env python3
"""Minimal stand-in for the native API, used by the honk-ctl flow test."""

from __future__ import annotations

import http.server
import json
import sys


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/api":
            body = json.dumps(
                {
                    "api_major": 1,
                    "auth": {"mode": "password", "setup_required": True},
                    "name": "daeuniverse/native",
                }
            ).encode()
        elif self.path.startswith("/ui/"):
            body = b"<!doctype html><title>doona fake</title>"
        else:
            self.send_response(404)
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_args: object) -> None:
        return


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 19527
    http.server.HTTPServer(("127.0.0.1", port), Handler).serve_forever()
