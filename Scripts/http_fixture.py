"""Loopback fixture shared by the simulator and the portable transport check."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import Request, urlopen
from urllib.error import HTTPError
from threading import Thread
import hashlib
import sys
import time

BLOCK = bytes(range(256)) * 128
SIZE = len(BLOCK) * 128


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/file.bin")
            self.end_headers()
            return
        if self.path not in ("/file.bin", "/slow", "/unknown", "/break"):
            self.send_error(404)
            return
        header = self.headers.get("Range")
        try:
            offset = int(header.removeprefix("bytes=").removesuffix("-")) if header else 0
            if not 0 <= offset < SIZE:
                raise ValueError()
        except ValueError:
            self.send_error(416)
            return
        self.send_response(206 if header else 200)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("ETag", '"nagi-v1"')
        if header:
            self.send_header("Content-Range", f"bytes {offset}-{SIZE-1}/{SIZE}")
        if self.path != "/unknown":
            self.send_header("Content-Length", str(SIZE - offset))
        self.end_headers()
        try:
            while offset < SIZE:
                chunk = BLOCK[offset % len(BLOCK):]
                self.wfile.write(chunk)
                offset += len(chunk)
                if self.path == "/break":
                    return
                if self.path == "/slow":
                    time.sleep(0.02)
        except (ConnectionError, OSError):
            pass


def check(server):
    from http.client import IncompleteRead
    base = f"http://127.0.0.1:{server.server_port}"
    Thread(target=server.serve_forever, daemon=True).start()
    expected = hashlib.sha256()
    for _ in range(128):
        expected.update(BLOCK)
    for path in ["/redirect", "/unknown", "/slow"]:
        result = hashlib.sha256()
        with urlopen(base + path, timeout=5) as response:
            if path == "/slow":
                result.update(response.read(72011))
            else:
                while chunk := response.read(65536):
                    result.update(chunk)
        if path == "/slow":
            request = Request(base + path, headers={"Range": "bytes=72011-", "If-Range": '"nagi-v1"'})
            with urlopen(request, timeout=5) as resumed:
                assert resumed.status == 206
                assert resumed.headers["Content-Range"] == f"bytes 72011-{SIZE-1}/{SIZE}"
                while chunk := resumed.read(65536):
                    result.update(chunk)
        assert result.digest() == expected.digest()
    for path, status in [("/404", 404), ("/file.bin", 416)]:
        try:
            urlopen(Request(base + path, headers={"Range": f"bytes={SIZE}-"}))
            raise AssertionError(path)
        except HTTPError as error:
            assert error.code == status
    with urlopen(base + "/break") as response:
        try:
            response.read()
            raise AssertionError("truncation not detected")
        except IncompleteRead as error:
            assert len(error.partial) == len(BLOCK)
    server.shutdown()
    print("HTTP fixture passed: redirect, unknown length, pause/range + SHA256, 404, 416, truncated body")


if __name__ == "__main__":
    test = "--check" in sys.argv
    with ThreadingHTTPServer(("127.0.0.1", 0 if test else 18086), Handler) as server:
        check(server) if test else server.serve_forever()
