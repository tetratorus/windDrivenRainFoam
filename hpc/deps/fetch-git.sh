#!/usr/bin/env bash
# Fetch a pinned upstream git dependency at the commit recorded in deps/lock.yaml and verify it.
# usage: fetch-git.sh [--allow-modified] solver|tutorials DEST [REPO_URL]
# REPO_URL defaults to the lock.yaml repo (point it at an approved mirror if needed); the commit is always the
# lock.yaml one. An existing DEST is reused only if HEAD is that commit and (unless --allow-modified, for a case
# directory an earlier run wrote into) no tracked file is modified. Prints the commit.
set -euo pipefail
ALLOW_MODIFIED=; [ "${1:-}" = --allow-modified ] && { ALLOW_MODIFIED=1; shift; }
NAME=${1:?usage: $0 solver|tutorials DEST [REPO_URL]}
DEST=${2:?usage: $0 solver|tutorials DEST [REPO_URL]}
LOCK=${WDR_LOCK:-$(dirname "$0")/lock.yaml}
section() { awk -v s="$NAME:" '/^[^ #]/{in_s=($1==s)} in_s' "$LOCK"; }
SHA=$(section | grep -Eo '\b[0-9a-f]{40}\b' | head -1 || true)
REPO=${3:-$(section | awk '$1=="repo:"{print $2; exit}')}
[ -n "$SHA" ] && [ -n "$REPO" ] || { echo "fetch-git: no repo/commit for '$NAME' in $LOCK" >&2; exit 1; }
if [ ! -e "$DEST" ]; then
  tmp="$DEST.tmp.$$"; trap 'rm -rf "$tmp"' EXIT
  git init -q "$tmp"
  git -C "$tmp" fetch -q --depth 1 "$REPO" "$SHA"
  git -C "$tmp" -c advice.detachedHead=false checkout -q --detach "$SHA"
  mv "$tmp" "$DEST"; trap - EXIT
fi
HEAD=$(git -C "$DEST" rev-parse --verify -q 'HEAD^{commit}' || true)
if [ "$HEAD" != "$SHA" ]; then
  echo "fetch-git: $DEST is at '${HEAD:-not a git checkout}', lock.yaml pins $NAME to $SHA; remove $DEST to re-fetch" >&2
  exit 1
fi
if [ -z "$ALLOW_MODIFIED" ] && [ -n "$(git -C "$DEST" status --porcelain --untracked-files=no)" ]; then
  echo "fetch-git: $DEST has modified tracked files; remove $DEST to re-fetch" >&2
  exit 1
fi
echo "$SHA"
