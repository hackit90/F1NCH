"""Serve a loopback-only measurement fixture and run the Swift integration tests."""
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs


class Fixture(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def handle(self):
        try:
            super().handle()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_POST(self):
        body_length = int(self.headers["Content-Length"])
        left = body_length
        while left:
            part = self.rfile.read(min(left, 8000))
            if not part:
                return
            left -= len(part)
            time.sleep(0.010)
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.send_header("CF-Meta-Upload-Bytes", str(body_length))
        self.end_headers()

    def do_GET(self):
        url = urlsplit(self.path)
        size = int(parse_qs(url.query)["bytes"][0])
        if url.path.startswith("/slow/"):
            time.sleep(0.75)
        elif size == 0:
            # A zero-byte loopback response can finish between consecutive
            # chunks. Give the load probe time to overlap actual data transfer.
            time.sleep(0.075)
        error = url.path.startswith("/reject/")
        redirect = url.path.startswith("/redirect/")
        if url.path.startswith("/short/") and size > 0:
            size -= 1
        try:
            self.send_response(503 if error else 302 if redirect else 200)
            self.send_header("Content-Length", str(size))
            if redirect:
                self.send_header("Location", "/__down?bytes=0")
            self.send_header("CF-Meta-Colo", "TST")
            self.end_headers()
            while size:
                count = min(size, 8000)
                self.wfile.write(bytes(count))
                size -= count
                time.sleep(0.025)
        except (BrokenPipeError, ConnectionResetError):
            pass


with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        subprocess.run([sys.argv[1], f"http://127.0.0.1:{server.server_port}"], check=True)
    finally:
        server.shutdown()
