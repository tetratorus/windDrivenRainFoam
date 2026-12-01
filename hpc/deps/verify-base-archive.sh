#!/usr/bin/env bash
# Verify a `docker save` archive (legacy or OCI layout) holds exactly the pinned base image:
# its config blob must hash to image.base_image_config in deps/lock.yaml (the linux/amd64 config
# of image.base_image), and every layer must hash (uncompressed) to the config's rootfs.diff_ids.
# Exits non-zero on any mismatch. Usage: verify-base-archive.sh ARCHIVE [EXPECTED_CONFIG_DIGEST]
set -euo pipefail
ARCHIVE=${1:?archive}
[ -f "$ARCHIVE" ] || { echo "verify-base-archive: $ARCHIVE: not a file" >&2; exit 1; }
ARCHIVE=$(realpath -- "$ARCHIVE")
cd "$(dirname "$0")/.."
EXPECTED=${2:-$(sed -n 's/^[[:space:]]*base_image_config:[[:space:]]*\([^[:space:]]*\).*/\1/p' deps/lock.yaml)}
[ -n "$EXPECTED" ] || { echo "verify-base-archive: no image.base_image_config in deps/lock.yaml" >&2; exit 1; }
python3 - "$ARCHIVE" "$EXPECTED" <<'PY'
import collections, gzip, hashlib, json, sys, tarfile
archive, expected = sys.argv[1:]
def fail(msg):
    sys.exit(f"verify-base-archive: {archive}: {msg}")
def sha256(f):
    h = hashlib.sha256()
    for chunk in iter(lambda: f.read(1 << 20), b""):
        h.update(chunk)
    return "sha256:" + h.hexdigest()
with tarfile.open(archive) as tar:
    names = collections.Counter(m.name.lstrip("./") for m in tar.getmembers())
    if any(n > 1 for n in names.values()):
        fail("duplicate entries")
    def member(name):
        name = name.lstrip("./")
        if name not in names:
            fail(f"missing {name}")
        f = tar.extractfile(name)
        if f is None:
            fail(f"{name} is not a file")
        return f
    manifest = json.load(member("manifest.json"))
    if len(manifest) != 1:
        fail(f"expected exactly one image, found {len(manifest)}")
    config_raw = member(manifest[0]["Config"]).read()
    got = "sha256:" + hashlib.sha256(config_raw).hexdigest()
    if got != expected:
        fail(f"config digest {got} != pinned {expected}")
    diff_ids = json.loads(config_raw)["rootfs"]["diff_ids"]
    layers = manifest[0]["Layers"]
    if len(layers) != len(diff_ids):
        fail(f"{len(layers)} layers but config pins {len(diff_ids)}")
    for path, want in zip(layers, diff_ids):
        f = member(path)
        gz = f.read(2) == b"\x1f\x8b"
        f.seek(0)
        got = sha256(gzip.GzipFile(fileobj=f) if gz else f)
        if got != want:
            fail(f"layer {path} digest {got} != config diff_id {want}")
print(f"verify-base-archive: {archive} matches pinned config {expected}")
PY
