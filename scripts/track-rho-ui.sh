#!/usr/bin/env bash
# Moves Cargo.lock to the latest commit of the rho-ui branch Cargo.toml
# tracks, and mirrors rho-ui's rho-protocol patch at that commit: copied
# when rho-ui patches rho-protocol (on its main, between releases), removed
# when it doesn't (a release builds on the published crate). rho-mobile
# never picks a rho-protocol rev of its own. CI runs it before it builds;
# run it by hand to take rho-ui's latest.
set -euo pipefail

cd "$(dirname "$0")/.."

repo=$(sed -n 's/^rho-ui-core = { git = "\([^"]*\)".*/\1/p' Cargo.toml)
branch=$(sed -n 's/^rho-ui-core = .*branch = "\([^"]*\)".*/\1/p' Cargo.toml)
if [ -z "$repo" ] || [ -z "$branch" ]; then
  echo "track-rho-ui: no rho-ui-core git branch in Cargo.toml" >&2
  exit 1
fi

sha=$(git ls-remote "$repo" "refs/heads/$branch" | cut -f1)
if [ -z "$sha" ]; then
  echo "track-rho-ui: $repo has no branch $branch" >&2
  exit 1
fi

# rho-ui's Cargo.toml at that commit, and its rho-protocol line under
# [patch.crates-io], if any.
raw=${repo/github.com/raw.githubusercontent.com}
manifest=$(curl -fsSL "$raw/$sha/Cargo.toml")
patch=$(printf '%s\n' "$manifest" | awk '
  /^\[/ { inside = ($0 == "[patch.crates-io]") ; next }
  inside && /^rho-protocol[[:space:]]*=/ { print }
')

# Ours is the last section of Cargo.toml, from its marker comment on:
# drop it, then write it again from rho-ui's.
marker='# rho-protocol as rho-ui patches it'
tmp=$(mktemp)
awk -v marker="$marker" 'index($0, marker) == 1 { exit } { print }' Cargo.toml > "$tmp"
# No blank lines left at the end.
printf '%s\n' "$(cat "$tmp")" > "$tmp.trimmed"
if [ -n "$patch" ]; then
  cat >> "$tmp.trimmed" <<EOF

$marker at the commit Cargo.lock
# resolves rho-ui-core to, or two rho-protocols collide; gone when rho-ui
# has none. Don't edit it by hand: scripts/track-rho-ui.sh copies it.
[patch.crates-io]
$patch
EOF
fi
cat "$tmp.trimmed" > Cargo.toml
rm -f "$tmp" "$tmp.trimmed"

[ -f Cargo.lock ] || cargo generate-lockfile
cargo update -p rho-ui-core --precise "$sha"
cargo update -p rho-protocol

locked=$(sed -n 's|^source = "git+.*rho-ui?branch=.*#\([0-9a-f]*\)"|\1|p' Cargo.lock | head -n 1)
if [ "$locked" != "$sha" ]; then
  echo "track-rho-ui: Cargo.lock has rho-ui ${locked:-nothing}, not $sha" >&2
  exit 1
fi
echo "rho-ui $branch at $sha; rho-protocol: ${patch:-the published crate}"
