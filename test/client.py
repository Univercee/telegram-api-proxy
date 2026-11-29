"""What the servers do in the test of the proxy (test.sh); each command prints what the
test compares.

    client.py ask HOST:PORT [USER:PASSWORD]   ask the proxy (ASK_PROXY, "proxy" unless
                                              said) for a tunnel: prints its status
    client.py call METHOD                     call the Bot API through the proxy, as a bot
                                              written in Python does (PROXY_URL): prints the
                                              answer, or FAIL and why
    client.py banner PORT                     what answers at a port of this server: the
                                              first bytes, or "closed"
"""

from __future__ import annotations

import base64
import json
import os
import socket
import sys
import urllib.error
import urllib.request

TOKEN = "123456:test-token"


def ask(target: str, credentials: str = "") -> None:
    request = f"CONNECT {target} HTTP/1.1\r\nHost: {target}\r\n"
    if credentials:
        basic = base64.b64encode(credentials.encode()).decode()
        request += f"Proxy-Authorization: Basic {basic}\r\n"
    proxy = os.environ.get("ASK_PROXY", "proxy")
    with socket.create_connection((proxy, 8888), timeout=10) as connection:
        connection.sendall(f"{request}\r\n".encode())
        line = connection.makefile("rb").readline().decode()
    print(line.split()[1] if line else "closed")


def call(method: str) -> None:
    proxy = os.environ.get("PROXY_URL", "")
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({"https": proxy} if proxy else {})
    )
    try:
        with opener.open(f"https://api.telegram.org/bot{TOKEN}/{method}", timeout=5) as response:
            print(json.dumps(json.load(response)["ok"]))
    except (OSError, ValueError) as exc:
        print(f"FAIL {exc}")


def banner(port: str) -> None:
    with socket.create_connection(("127.0.0.1", int(port)), timeout=10) as connection:
        try:
            print(connection.recv(4).decode(errors="replace") or "closed")
        except OSError:
            print("closed")


if __name__ == "__main__":
    {"ask": ask, "call": call, "banner": banner}[sys.argv[1]](*sys.argv[2:])
