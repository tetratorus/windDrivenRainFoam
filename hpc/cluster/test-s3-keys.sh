#!/usr/bin/env bash
# Check s3-keys.sh: valid config, random per clean state, stable across reruns, nothing committed.
set -euo pipefail
cd "$(dirname "$0")"
a=$(mktemp -d) b=$(mktemp -d); trap 'rm -rf "$a" "$b"' EXIT
STATE_DIR=$a ./s3-keys.sh; STATE_DIR=$b ./s3-keys.sh
python3 -m json.tool "$a/s3.json" > /dev/null
cmp -s "$a/s3-wdradmin.env" "$b/s3-wdradmin.env" && { echo "FAIL: keys equal on two clean states"; exit 1; }
cp "$a/s3.json" "$a/s3.json.1"; STATE_DIR=$a ./s3-keys.sh
cmp -s "$a/s3.json" "$a/s3.json.1" || { echo "FAIL: keys changed on rerun"; exit 1; }
[ "$(stat -c %a "$a/s3-wdradmin.env")" = 600 ] || { echo "FAIL: key file not 0600"; exit 1; }
! git grep -nE '"secretKey"|AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY):|S3_(ACCESS|SECRET)_KEY:-' -- . ':!test-s3-keys.sh' ':!s3-keys.sh' || { echo "FAIL: S3 secret in git"; exit 1; }
echo "OK"
