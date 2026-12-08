#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

import argparse
import csv
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import signal
import ssl
import subprocess
import threading
import time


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


def monitor_traffic(interface, directory, stopped, timeout):
    statistics = Path("/sys/class/net") / interface / "statistics"
    deadline = time.monotonic() + timeout
    (directory / "interface.txt").write_text(interface + "\n")
    with (directory / "traffic.csv").open("w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(["time", "monotonic", "rx_bytes", "tx_bytes"])
        while True:
            writer.writerow([f"{time.time():.6f}", f"{time.monotonic():.6f}",
                             int((statistics / "rx_bytes").read_text()), int((statistics / "tx_bytes").read_text())])
            handle.flush()
            (directory / "ready").touch()
            if stopped.is_set() or time.monotonic() >= deadline:
                break
            stopped.wait(min(1, max(0, deadline - time.monotonic())))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind", required=True)
    parser.add_argument("--directory", type=Path, required=True)
    parser.add_argument("--load", required=True)
    parser.add_argument("--timeout", type=int, required=True)
    parser.add_argument("--interface", required=True)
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
        (args.directory / "server.pid").write_text(str(os.getpid()))
        monitor_traffic(args.interface, args.directory, stopped, args.timeout)
    finally:
        (args.directory / "ready").unlink(missing_ok=True)
        (args.directory / "server.pid").unlink(missing_ok=True)
        for server in servers:
            server.server_close()


if __name__ == "__main__":
    main()
