#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import signal
import ssl
import subprocess
import threading


class FlowHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.split("?", 1)[0] != "/flow":
            self.send_error(404)
            return
        body = bytes(100 * 1024)
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass
        self.close_connection = True

    def log_message(self, *_):
        pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind", required=True)
    parser.add_argument("--directory", type=Path, required=True)
    parser.add_argument("--load", required=True)
    parser.add_argument("--timeout", type=int, required=True)
    args = parser.parse_args()
    args.directory.mkdir(parents=True, exist_ok=True)
    stopped = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: stopped.set())
    signal.signal(signal.SIGINT, lambda *_: stopped.set())
    servers = []
    try:
        for load, port in (("short-flows", 8000), ("short-tls-flows", 8443)):
            if load not in args.load.split(","):
                continue
            server = ThreadingHTTPServer((args.bind, port), FlowHandler)
            servers.append(server)
            if load == "short-tls-flows":
                cert, key = args.directory / "cert.pem", args.directory / "key.pem"
                subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                                "-subj", "/CN=network-power-test", "-keyout", str(key), "-out", str(cert)],
                               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
                context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
                context.load_cert_chain(cert, key)
                server.socket = context.wrap_socket(server.socket, server_side=True)
            threading.Thread(target=server.serve_forever, daemon=True).start()
        if not servers:
            raise ValueError("No short-flow loads selected")
        (args.directory / "server.pid").write_text(str(os.getpid()))
        (args.directory / "ready").touch()
        stopped.wait(args.timeout)
    finally:
        (args.directory / "ready").unlink(missing_ok=True)
        (args.directory / "server.pid").unlink(missing_ok=True)
        for server in servers:
            server.server_close()


if __name__ == "__main__":
    main()
