"""Offline checks. No sockets, account information or real subscription URLs."""

import contextlib
import io
import unittest
from unittest.mock import patch

import handler


NONCE = "0123456789abcdef" * 2


class OriginContract(unittest.TestCase):
    def request(self, query="nonce=" + NONCE, path="/scope-probe", method="GET"):
        replies = []
        output = io.StringIO()
        env = {
            "PATH_INFO": path,
            "REQUEST_METHOD": method,
            "QUERY_STRING": query,
            "HTTP_ACCEPT_ENCODING": "gzip, br",
            "HTTP_AUTHORIZATION": "Bearer should-not-be-echoed",
        }
        with contextlib.redirect_stderr(output), contextlib.redirect_stdout(output):
            body = b"".join(handler.application(env, lambda status, h: replies.append((status, h))))
        self.assertEqual(output.getvalue(), "")
        self.assertEqual(len(replies), 1)
        status, headers = replies[0]
        self.assertNotIn("should-not-be-echoed", str(headers))
        self.assertEqual(len(headers), len(dict(headers)))
        headers = dict(headers)
        self.assertEqual(headers["Content-Length"], str(len(body)))
        self.assertIn("no-store", headers["Cache-Control"].split(", "))
        self.assertNotIn("Content-Encoding", headers)
        self.assertNotIn("Set-Cookie", headers)
        self.assertNotIn("Location", headers)
        return int(status[:3]), headers, body

    def test_exact_fresh_body_and_nonce(self):
        first, second = b"a" * 65536, b"b" * 65536
        with patch.object(handler.os, "urandom", side_effect=[first, second]) as generate:
            status, headers, body = self.request()
            self.assertEqual(status, 200)
            self.assertEqual(headers["Content-Type"], "application/octet-stream")
            self.assertEqual(headers["Content-Length"], "65536")
            self.assertEqual(headers["X-Probe-Nonce"], NONCE)
            self.assertEqual(body, first)
            self.assertEqual(self.request()[2], second)
            self.assertEqual(generate.call_count, 2)
            generate.assert_called_with(65536)

    def test_reject_extra_missing_or_unsafe_nonce_without_generating_payload(self):
        with patch.object(handler.os, "urandom") as generate:
            for query in ["", "nonce=", "nonce=" + NONCE[:-1], "nonce=" + NONCE + "0",
                          "nonce=" + NONCE.upper(), "nonce=" + NONCE + "&nonce=" + NONCE,
                          "nonce=" + NONCE + "&foo=1", "nonce=" + NONCE + "\r\n",
                          "nonce=" + NONCE + "%0d%0aHeader:value", "nonce=" + "а" * 32]:
                with self.subTest(query=query):
                    status, headers, body = self.request(query=query)
                    self.assertEqual(status, 400)
                    self.assertNotIn("X-Probe-Nonce", headers)
                    self.assertEqual(body, b"")
            generate.assert_not_called()

    def test_methods_and_path(self):
        for method in ["HEAD", "POST", "PUT", "DELETE", "OPTIONS"]:
            status, headers, body = self.request(method=method)
            self.assertEqual(status, 405)
            self.assertEqual(headers["Allow"], "GET")
            self.assertEqual(body, b"")
        self.assertEqual(self.request(path="/scope-probe/")[0], 404)

    def test_real_random_payload(self):
        status, headers, body = self.request()
        self.assertEqual(status, 200)
        self.assertEqual(headers["X-Probe-Nonce"], NONCE)
        self.assertEqual(len(body), 65536)
        self.assertNotEqual(body, self.request()[2])


if __name__ == "__main__":
    unittest.main()
