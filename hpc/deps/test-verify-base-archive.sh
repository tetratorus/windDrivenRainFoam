#!/usr/bin/env bash
# Offline check of verify-base-archive.sh: a matching archive passes; a tampered layer, a different
# config, an extra image and a legacy-format mismatch are all rejected.
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
python3 - "$T" <<'PY'
import gzip, hashlib, io, json, sys, tarfile
d = sys.argv[1]
def sha(b): return "sha256:" + hashlib.sha256(b).hexdigest()
def layer(content):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w") as t:
        ti = tarfile.TarInfo("hello"); ti.size = len(content); t.addfile(ti, io.BytesIO(content))
    return buf.getvalue()
good_layer = layer(b"pinned"); evil_layer = layer(b"evil")
def config(lay): return json.dumps({"architecture": "amd64", "os": "linux", "rootfs": {"type": "layers", "diff_ids": [sha(lay)]}}).encode()
cfg = config(good_layer)
open(f"{d}/expected", "w").write(sha(cfg))
def write(name, files):
    with tarfile.open(f"{d}/{name}.tar", "w") as t:
        for n, b in files.items():
            ti = tarfile.TarInfo(n); ti.size = len(b); t.addfile(ti, io.BytesIO(b))
def oci(cfg_b, lay_b, extra=False):
    cd, ld = sha(cfg_b)[7:], hashlib.sha256(gzip.compress(lay_b)).hexdigest()
    entry = {"Config": f"blobs/sha256/{cd}", "RepoTags": None, "Layers": [f"blobs/sha256/{ld}"]}
    return {"manifest.json": json.dumps([entry] * (2 if extra else 1)).encode(),
            f"blobs/sha256/{cd}": cfg_b, f"blobs/sha256/{ld}": gzip.compress(lay_b)}
write("good", oci(cfg, good_layer))
write("tampered-layer", {**oci(cfg, good_layer), **{k: gzip.compress(evil_layer) for k in oci(cfg, good_layer) if k.endswith(hashlib.sha256(gzip.compress(good_layer)).hexdigest())}})
write("other-image", oci(config(evil_layer), evil_layer))
write("two-images", oci(cfg, good_layer, extra=True))
write("legacy-good", {"manifest.json": json.dumps([{"Config": sha(cfg)[7:] + ".json", "Layers": ["l/layer.tar"]}]).encode(),
                      sha(cfg)[7:] + ".json": cfg, "l/layer.tar": good_layer})
write("legacy-tampered", {"manifest.json": json.dumps([{"Config": sha(cfg)[7:] + ".json", "Layers": ["l/layer.tar"]}]).encode(),
                          sha(cfg)[7:] + ".json": cfg, "l/layer.tar": evil_layer})
PY
EXP=$(cat "$T/expected") rc=0
for a in good legacy-good; do
  ./verify-base-archive.sh "$T/$a.tar" "$EXP" >/dev/null || { echo "FAIL: $a rejected"; rc=1; }
done
for a in tampered-layer other-image two-images legacy-tampered; do
  if ./verify-base-archive.sh "$T/$a.tar" "$EXP" 2>/dev/null; then echo "FAIL: $a accepted"; rc=1; fi
done
./verify-base-archive.sh "$T/good.tar" 2>/dev/null && { echo "FAIL: synthetic archive matched the lock.yaml pin"; rc=1; }
[ $rc = 0 ] && echo "verify-base-archive: all checks passed"
exit $rc
