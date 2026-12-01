#!/usr/bin/env python3
"""Check that case sources are limited to the case bucket (no S3 or Slurm needed).

  python3 hpc/operator/test_case_source.py
"""
import argparse, json, os, pathlib, sys, tempfile, threading, types, urllib.error, urllib.request
from http.server import ThreadingHTTPServer
from importlib.machinery import SourceFileLoader

os.environ.setdefault("WDR_SHARED", tempfile.mkdtemp())
sys.modules.setdefault("boto3", types.ModuleType("boto3"))
HERE = pathlib.Path(__file__).resolve().parent
web = SourceFileLoader("wdr_web", str(HERE / "wdr-web")).load_module()
wdr = web.wdr


def exits(fn, *a):
    try:
        fn(*a)
    except SystemExit:
        return True
    return False


assert exits(wdr.split, "s3://other-bucket/x")
assert wdr.split(f"s3://{wdr.CASES}/uploads/a.tar.gz") == (wdr.CASES, "uploads/a.tar.gz")
for b in (wdr.IMAGES, wdr.RESULTS):
    assert wdr.split(f"s3://{b}/k")[0] == b
case = lambda c: argparse.Namespace(case=c, image="v", nodes=1, ntasks_per_node=1)
wdr.fetch_image = lambda v: (_ for _ in ()).throw(AssertionError("fetched image for a rejected case"))
assert exits(wdr.submit, case(f"s3://{wdr.RESULTS}/x"))
assert exits(wdr.submit, case("s3://other-bucket/x"))

calls = []
web.subprocess = types.SimpleNamespace(run=lambda cmd, **k: calls.append(cmd) or types.SimpleNamespace(
    returncode=0, stdout='{"job": "1"}', stderr=""))
srv = ThreadingHTTPServer(("127.0.0.1", 0), web.H)
threading.Thread(target=srv.serve_forever, daemon=True).start()


def post(s3):
    req = urllib.request.Request(f"http://127.0.0.1:{srv.server_port}/api/submit", method="POST",
                                 data=json.dumps({"source": "s3", "s3": s3, "image": "v1"}).encode())
    if hasattr(web, "TOKEN") and web.TOKEN:
        req.add_header("Authorization", f"Bearer {web.TOKEN}")
    try:
        return urllib.request.urlopen(req).status
    except urllib.error.HTTPError as e:
        return e.code


for bad in ("/etc", "/home/operator1", "s3://other-bucket/x", f"s3://{wdr.RESULTS}/x", f"s3://{wdr.CASES}/x",
            f"s3://{wdr.CASES}/uploads/../x", f"s3://{wdr.CASES}/uploads/a\n", "--help", None, 1):
    assert post(bad) == 400, bad
assert not calls, calls
ok = f"s3://{wdr.CASES}/uploads/20260101T000000-case.tar.gz"
assert post(ok) == 200
assert calls[-1][-2:] == ["--", ok] and calls[-1].index("--") > calls[-1].index("submit"), calls[-1]
srv.shutdown()
print("ok: case sources limited to", f"s3://{wdr.CASES}/uploads/")
