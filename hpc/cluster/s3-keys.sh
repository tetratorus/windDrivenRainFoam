#!/usr/bin/env bash
# Generate the local SeaweedFS S3 identities once, under $STATE_DIR (gitignored):
#   $STATE_DIR/s3-<name>.env  AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY for a node (compose env_file)
#   $STATE_DIR/s3.json        SeaweedFS -s3.config listing every identity
# Keys are random per cluster and kept across restarts; delete the .env file to rotate one.
set -euo pipefail
: "${STATE_DIR:?set STATE_DIR}"
mkdir -p "$STATE_DIR"
umask 077
rand() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }
identities=
identity() {  # name, SeaweedFS actions as a JSON list
  local f="$STATE_DIR/s3-$1.env" key secret
  [ -s "$f" ] || printf 'AWS_ACCESS_KEY_ID=%s\nAWS_SECRET_ACCESS_KEY=%s\n' "$1-$(rand 8)" "$(rand 32)" > "$f"
  key=$(sed -n 's/^AWS_ACCESS_KEY_ID=//p' "$f"); secret=$(sed -n 's/^AWS_SECRET_ACCESS_KEY=//p' "$f")
  identities+="${identities:+,
  }{\"name\":\"$1\",\"credentials\":[{\"accessKey\":\"$key\",\"secretKey\":\"$secret\"}],\"actions\":$2}"
}
identity wdradmin '["Admin","Read","Write","List","Tagging"]'
printf '{"identities":[\n  %s\n]}\n' "$identities" > "$STATE_DIR/s3.json"
