"""Telegram's Bot API, as far as a test of the proxy needs it: over TLS as
api.telegram.org, with the certificate of a test authority made at start.

    telegram.py serve    answer on port 443; the authority's certificate goes to /tls/ca.pem
    telegram.py ready    whether it answers (the healthcheck)
    telegram.py asked    what it was asked, one JSON line each
"""

from __future__ import annotations

import http.server
import json
import socket
import ssl
import subprocess
import sys
import urllib.parse
from pathlib import Path
from typing import Any

TOKEN = "123456:test-token"
CHAT = {"id": -100500, "type": "group", "title": "Team"}
WORK = Path("/tmp/authority")
ASKED = Path("/tmp/asked.jsonl")
PUBLISHED = Path("/tls/ca.pem")


def certificates() -> None:
    """A test authority, and a certificate of it for api.telegram.org."""
    WORK.mkdir(exist_ok=True)

    def openssl(*args: str) -> None:
        subprocess.run(["openssl", *args], check=True, capture_output=True, cwd=WORK)

    key = ["-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes"]
    openssl(
        "req", "-x509", *key, "-days", "2", "-subj", "/CN=Test authority",
        "-keyout", "ca.key", "-out", "ca.pem",
        "-addext", "basicConstraints=critical,CA:TRUE",
        "-addext", "keyUsage=critical,keyCertSign,cRLSign",
    )  # fmt: skip
    openssl(
        "req", *key, "-subj", "/CN=api.telegram.org",
        "-keyout", "server.key", "-out", "server.csr",
    )  # fmt: skip
    (WORK / "server.ext").write_text(
        "subjectAltName=DNS:api.telegram.org\n"
        "basicConstraints=critical,CA:FALSE\n"
        "keyUsage=critical,digitalSignature\n"
        "extendedKeyUsage=serverAuth\n"
        "subjectKeyIdentifier=hash\n"
        "authorityKeyIdentifier=keyid\n"
    )
    openssl(
        "x509", "-req", "-in", "server.csr", "-CA", "ca.pem", "-CAkey", "ca.key",
        "-CAcreateserial", "-days", "2", "-out", "server.pem", "-extfile", "server.ext",
    )  # fmt: skip
    PUBLISHED.write_bytes((WORK / "ca.pem").read_bytes())


class Api(http.server.BaseHTTPRequestHandler):
    def answer(self, status: int, body: dict[str, Any]) -> None:
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def respond(self) -> None:
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length).decode() if length else ""
        path, _, query = self.path.partition("?")
        bot, _, method = path.strip("/").partition("/")
        if self.headers.get("Content-Type", "").startswith("application/json"):
            fields = json.loads(raw or "{}")
        else:
            fields = dict(urllib.parse.parse_qsl(raw or query))
        record = {"method": method, "token": bot == f"bot{TOKEN}", **fields}
        with ASKED.open("a") as asked:
            asked.write(json.dumps(record) + "\n")
        if bot != f"bot{TOKEN}":
            self.answer(401, {"ok": False, "error_code": 401, "description": "Unauthorized"})
        elif method == "getChat":
            self.answer(200, {"ok": True, "result": CHAT})
        elif method == "sendMessage":
            message = {"message_id": 1, "date": 0, "chat": CHAT, "text": fields.get("text", "")}
            self.answer(200, {"ok": True, "result": message})
        else:
            self.answer(404, {"ok": False, "error_code": 404, "description": "Not Found"})

    do_GET = respond
    do_POST = respond

    def log_message(self, format: str, *args: Any) -> None:
        pass


def serve() -> None:
    certificates()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(WORK / "server.pem", WORK / "server.key")
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 443), Api)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()


def ready() -> None:
    if not PUBLISHED.exists():
        sys.exit(1)
    socket.create_connection(("127.0.0.1", 443), timeout=2).close()


if __name__ == "__main__":
    command = sys.argv[1]
    if command == "serve":
        serve()
    elif command == "ready":
        ready()
    elif command == "asked":
        print(ASKED.read_text() if ASKED.exists() else "", end="")
