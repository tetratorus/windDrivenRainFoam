#!/usr/bin/env python3
"""Check that wdr-web refuses oversized request bodies with 413 before reading them,
and streams uploads to disk. Run: python3 hpc/operator/test_wdr_web_limits.py"""
import os, pathlib, socket, sys, threading, types
from http.server import ThreadingHTTPServer
from importlib.machinery import SourceFileLoader

HERE = pathlib.Path(__file__).resolve().parent
os.environ["WDR_WEB_MAX_UPLOAD"] = "5000"
try:
    import boto3  # noqa: F401
except ImportError:
    sys.modules["boto3"] = types.ModuleType("boto3")
web = SourceFileLoader("wdr_web", str(HERE / "wdr-web")).load_module()
put = []
web.wdr.put = lambda local, uri: put.append((pathlib.Path(local).read_bytes(), uri))

srv = ThreadingHTTPServer(("127.0.0.1", 0), web.H)
threading.Thread(target=srv.serve_forever, daemon=True).start()


def post(path, length, body=b""):
    s = socket.create_connection(srv.server_address, timeout=5)
    hdr = f"POST {path} HTTP/1.1\r\nHost: x\r\n" + (f"Content-Length: {length}\r\n" if length is not None else "")
    s.sendall(hdr.encode() + b"\r\n" + body)
    resp = b""
    while chunk := s.recv(65536):
        resp += chunk
    s.close()
    return int(resp.split()[1]), resp


fails = []
def check(name, got, want):
    print(f"{'ok  ' if got == want else 'FAIL'} {name}: {got}")
    if got != want:
        fails.append(name)

check("submit over 64 KB, no body sent", post("/api/submit", 10 << 30)[0], 413)
check("upload over WDR_WEB_MAX_UPLOAD, no body sent", post("/api/upload?name=c.tar.gz", 5001)[0], 413)
check("upload without Content-Length", post("/api/upload", None)[0], 411)
check("bad Content-Length", post("/api/submit", "-1")[0], 400)
check("empty Content-Length", post("/api/upload", "")[0], 400)
for bad in ("+0", "0_0", "1e3"):
    check(f"Content-Length {bad!r}", post("/api/submit", bad)[0], 400)
data = bytes(range(256)) * 16
code, _ = post("/api/upload?name=c.tar.gz", len(data), data)
check("upload within limit", code, 200)
check("uploaded bytes intact", put and put[0][0] == data, True)
srv.shutdown()
sys.exit(1 if fails else 0)
