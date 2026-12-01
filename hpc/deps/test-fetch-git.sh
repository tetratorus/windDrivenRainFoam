#!/usr/bin/env bash
# Offline check of fetch-git.sh against a local upstream repo and a throwaway lock file.
set -euo pipefail
F=$(cd "$(dirname "$0")" && pwd)/fetch-git.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; cd "$T"
g() { git -c user.name=t -c user.email=t@t "$@"; }
git init -q up; echo a > up/f; g -C up add f; g -C up commit -qm a; PIN=$(git -C up rev-parse HEAD)
echo b > up/f; g -C up commit -qam b; g -C up tag of-com_v2106; MOVED=$(git -C up rev-parse HEAD)
printf 'tutorials:\n  repo: file://%s/up\n  ref: of-com_v2106 @ %s\n' "$T" "$PIN" > lock.yaml
export WDR_LOCK=$T/lock.yaml
ok()   { "$@" >/dev/null 2>&1 || { echo "FAIL (expected success): $*"; exit 1; }; }
fail() { ! "$@" >/dev/null 2>&1 || { echo "FAIL (expected failure): $*"; exit 1; }; }
[ "$("$F" tutorials c1)" = "$PIN" ] && [ "$(cat c1/f)" = a ]   # pinned commit, not the moved tag
ok "$F" tutorials c1                                              # reuse of a verified checkout
git clone -q up c2; fail "$F" tutorials c2                       # pre-existing clone at the tag
mkdir c3; fail "$F" tutorials c3                                  # pre-existing non-git dir
echo x > c1/f; fail "$F" tutorials c1; ok "$F" --allow-modified tutorials c1
sed -i "s/$PIN/$(printf %040d 0)/" lock.yaml; fail "$F" tutorials c4; [ ! -e c4 ]  # unknown commit: nothing left behind
sed -i "s/$(printf %040d 0)/$MOVED/" lock.yaml; fail "$F" tutorials c1          # lock bumped: stale checkout refused
fail "$F" solver c5                                               # no lock entry
echo "fetch-git: all checks passed"
