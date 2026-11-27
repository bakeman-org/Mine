#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify BackgroundAssets TLS, cross-process registry, cancellation, and durable resumption."""

from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import select
import signal
import ssl
import subprocess
import sys
from tempfile import TemporaryDirectory
import threading
import time

from check_nsxpc_mach_service import build

DATA = bytes(range(256)) * 1024
REPLACEMENT = DATA[::-1]
FIRST = 65536
ETAG = '"mine-fixture-1"'


@contextmanager
def https_assets(folder):
    cert, key = folder / "ca.pem", folder / "server.key"
    subprocess.run([
        "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
        "-subj", "/CN=Mine BackgroundAssets",
        "-addext", "subjectAltName=IP:127.0.0.1",
        "-addext", "basicConstraints=critical,CA:TRUE",
        "-keyout", key, "-out", cert,
    ], env=dict(os.environ, OPENSSL_CONF="/dev/null"),
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    release = threading.Event()
    logs = []

    class Server(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *_):
            pass

        def do_GET(self):
            range_value = self.headers.get("Range")
            if_range = self.headers.get("If-Range")
            logs.append((self.path, range_value, if_range, self.headers.get("X-Test-Asset")))
            if self.path.startswith("/redirect-"):
                self.send_response(302)
                self.send_header("Location", self.path.replace("/redirect-", "/resume-", 1))
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            start = int(range_value[6:-1]) if range_value else 0
            changed = range_value and self.path.endswith("-changed")
            body = REPLACEMENT if changed else DATA
            if changed or (range_value and if_range != ETAG):
                start = 0
            self.send_response(206 if start else 200)
            self.send_header("Content-Length", str(len(body) - start))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("ETag", '"mine-fixture-2"' if changed else ETAG)
            if start:
                self.send_header("Content-Range", f"bytes {start}-{len(body) - 1}/{len(body)}")
            self.end_headers()
            try:
                if not range_value and (self.path.startswith("/resume") or self.path.startswith("/cancel")):
                    self.wfile.write(body[:FIRST])
                    self.wfile.flush()
                    release.wait(20)
                else:
                    self.wfile.write(body[start:])
                self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
                pass
            self.close_connection = True

    peer = ThreadingHTTPServer(("127.0.0.1", 0), Server)
    connection = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    connection.load_cert_chain(cert, key)
    peer.socket = connection.wrap_socket(peer.socket, server_side=True)
    server = threading.Thread(target=peer.serve_forever, daemon=True)
    server.start()
    try:
        yield f"https://127.0.0.1:{peer.server_port}", cert, logs
    finally:
        release.set()
        peer.shutdown()
        peer.server_close()
        server.join()


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-background-assets-") as temporary:
        folder = Path(temporary)
        guests = {}
        for arch, clang in (("x86_64", x86_clang), ("arm64", arm_clang)):
            scratch = folder / arch
            scratch.mkdir()
            guest_runtime = runtime if arch == "x86_64" else runtime / arch
            program = build(clang, linker, guest_runtime, arch, scratch, "background_assets.m",
                            ("BackgroundAssets",))
            guests[arch] = program.rename(scratch / "asset-client")

        with https_assets(folder) as (base, ca, requests):
            scenarios = (("x86_64", "arm64", False), ("arm64", "x86_64", False),
                         ("x86_64", "arm64", True))
            for index, (producer, consumer, changed) in enumerate(scenarios):
                env = dict(os.environ, XDG_STATE_HOME=str(folder / f"profile-{index}"),
                           SSL_CERT_FILE=str(ca), NO_PROXY="127.0.0.1", no_proxy="127.0.0.1")

                def command(arch, mode, url, size=len(DATA), *args):
                    return [mine, "run", "--arch", arch, "--runtime", runtime, guests[arch], mode,
                            url, str(size), *args]

                def run(arch, mode, url, size=len(DATA), *args):
                    result = subprocess.run(command(arch, mode, url, size, *args), env=env,
                                            capture_output=True, text=True, timeout=15)
                    if result.returncode:
                        raise RuntimeError(f"{arch} {mode}: exit {result.returncode}\n"
                                           f"{result.stdout}{result.stderr}")
                    return result.stdout

                path = f"/resume-{index}" + ("-changed" if changed else "")
                redirect = path.replace("/resume-", "/redirect-", 1)
                url = base + redirect
                process = subprocess.Popen(command(producer, "interrupt", url), env=env,
                                           stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                           start_new_session=True, bufsize=0)
                try:
                    deadline = time.monotonic() + 14
                    guest_pid = None
                    identity = None
                    observed = []
                    while time.monotonic() < deadline and (guest_pid is None or identity is None):
                        if not select.select([process.stdout], [], [], max(0, deadline - time.monotonic()))[0]:
                            break
                        row = process.stdout.readline().decode().split()
                        if not row:
                            break
                        observed.append(row)
                        if row[0] == "PROGRESS":
                            guest_pid = int(row[1])
                        elif row[0] == "IDENTITY":
                            identity = row[1]
                    if guest_pid is None or identity is None:
                        diagnostics = os.read(process.stderr.fileno(), 8000) if select.select(
                            [process.stderr], [], [], 0)[0] else b""
                        raise RuntimeError(f"{producer} transfer did not start: exit {process.poll()}, "
                                           f"stdout={observed}, stderr={diagnostics!r}, requests={requests}")
                    assert run(consumer, "inspect", url).strip() == f"QUEUED {identity}"
                    os.kill(guest_pid, signal.SIGKILL)
                    process.wait(timeout=10)
                finally:
                    if process.poll() is None:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait(timeout=5)
                    process.stdout.close()
                    process.stderr.close()

                response = run(consumer, "resume", url, len(DATA), identity)
                file = next(Path(line[5:]) for line in response.splitlines() if line.startswith("FILE "))
                assert file.read_bytes() == (REPLACEMENT if changed else DATA), file
                seen = [item for item in requests if item[0] == path]
                assert len(seen) == 2 and seen[0][1:3] == (None, None)
                redirects = [item for item in requests if item[0] == redirect]
                assert len(redirects) == 2 and all(item[1:3] == (None, None) for item in redirects)
                offset = int(seen[1][1][6:-1])
                assert 0 < offset <= FIRST and seen[1][2] == ETAG, seen
                assert all(item[3] == "background-assets-fixture" for item in seen), seen

                run(producer, "empty", url)
                if changed:
                    print(f"{producer} -> {consumer}: server changed validator, replaced all stale bytes")
                    continue
                run(consumer, "size", f"{base}/bad-size-{index}", len(DATA) + 1)
                run(producer, "cancel", f"{base}/cancel-{index}")
                run(consumer, "rejected", base.replace("https:", "http:"))
                run(consumer, "empty", url)
                print(f"{producer} -> {consumer}: resumed {offset} bytes after redirect, exact asset verified, "
                      "size mismatch, cancel and insecure URL rejected")


if __name__ == "__main__":
    main()
