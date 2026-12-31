#!/usr/bin/env python3
"""Stub Ember server for scripts/ui-gate.sh: fixed answers, a set delay, no writes."""
import http.server
import json
import pathlib
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
SERVER_DELAY, CLOCK_DELAY = 0.015, 0.060


def body(value):
    if isinstance(value, str):
        return (ROOT / value).read_bytes()
    return json.dumps(value).encode()


ANSWERS = {path: body(value) for path, value in json.loads(pathlib.Path(sys.argv[1]).read_text()).items()}


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self, status, data=b""):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        time.sleep(CLOCK_DELAY if path.startswith(("/v1/device/", "/v1/devices/clock-")) else SERVER_DELAY)
        data = ANSWERS.get(path)
        self.answer(200, data) if data is not None else self.answer(404, b'{"error":"not found"}')

    def refuse(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.answer(204)

    do_PUT = do_POST = do_DELETE = refuse

    def log_message(self, *_):
        pass


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        pass


server = Server(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
