"""Small WSGI endpoint for the Go Bull Smart Engine outbound check. TLS terminates at the reverse proxy."""

import io
import os
import re
import threading
from socketserver import ThreadingMixIn
from wsgiref.simple_server import WSGIRequestHandler, WSGIServer, make_server

PATH = "/scope-probe"
SIZE = 64 * 1024
_NONCE_QUERY = re.compile(r"nonce=([0-9a-f]{32})")


def application(environ, start_response):
    """Emit one fresh, uncompressed sample. Do not retain, log or echo arbitrary input."""
    headers = [
        ("Cache-Control", "no-store, no-transform"),
        ("Content-Type", "application/octet-stream"),
        ("X-Content-Type-Options", "nosniff"),
    ]
    body = b""
    if environ.get("PATH_INFO") != PATH:
        status = "404 Not Found"
    elif environ.get("REQUEST_METHOD") != "GET":
        status = "405 Method Not Allowed"
        headers.append(("Allow", "GET"))
    else:
        match = _NONCE_QUERY.fullmatch(environ.get("QUERY_STRING", ""))
        if match is None:
            status = "400 Bad Request"
        else:
            body = os.urandom(SIZE)
            headers.append(("X-Probe-Nonce", match.group(1)))
            status = "200 OK"
    headers.append(("Content-Length", str(len(body))))
    start_response(status, headers)
    return [body]


class _QuietHandler(WSGIRequestHandler):
    def log_message(self, fmt, *args):
        # BaseHTTPRequestHandler includes the request target even for invalid requests.
        pass

    def get_stderr(self):
        return io.StringIO()


class _LocalServer(ThreadingMixIn, WSGIServer):
    daemon_threads = True
    request_queue_size = 32
    _slots = threading.BoundedSemaphore(16)

    def process_request(self, request, client_address):
        request.settimeout(4)
        if not self._slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except Exception:
            self._slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self._slots.release()

    def handle_error(self, request, client_address):
        # Never forward a traceback, query, or client address to a request log.
        pass


if __name__ == "__main__":
    with make_server("127.0.0.1", 8765, application, _LocalServer, _QuietHandler) as server:
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
