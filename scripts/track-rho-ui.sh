#!/usr/bin/env bash
# Moves Cargo.lock to the latest commit of the rho-ui branch Cargo.toml
# tracks, and builds rho's crates as rho-ui builds them at that commit:
# each one rho-ui patches (on its main, between releases) patched here the
# same, its patch removed when rho-ui has none, and each one locked to the
# package rho-ui's own Cargo.lock records, not the newest release semver
# allows. rho-mobile never picks a rho crate of its own. CI builds the
# committed lock; .github/workflows/track-rho-ui.yml runs this daily, in
# its own pull request. Run it by hand only on that pull request's branch,
# or for a change that needs a newer rho-ui.
set -euo pipefail

cd "$(dirname "$0")/.."

# rho's crates rho-ui-core takes from crates.io. rho ships a new required
# field as a minor release, so a newer one than rho-ui's may not build.
crates='rho-protocol rho-a2ui'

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

# rho-ui's Cargo.toml at that commit, and its lines for our crates under
# [patch.crates-io], if any.
raw=${repo/github.com/raw.githubusercontent.com}
manifest=$(curl -fsSL "$raw/$sha/Cargo.toml")
patch=$(printf '%s\n' "$manifest" | awk -v crates="$crates" '
  /^\[/ { inside = ($0 == "[patch.crates-io]") ; next }
  inside {
    n = split(crates, names, " ")
    for (i = 1; i <= n; i++)
      if ($0 ~ ("^" names[i] "[[:space:]]*=")) print
  }
')

# The packages named $1 in the Cargo.lock on stdin, as "version source"
# lines.
packages() {
  awk -v name="name = \"$1\"" '
    /^\[/ { package = ($0 == "[[package]]"); found = 0; next }
    package && $0 == name { found = 1; next }
    found && /^version = / { version = $3 }
    found && /^source = / { print version, $3; found = 0 }
  ' | tr -d '"'
}

# Each crate's package in rho-ui's own Cargo.lock at that commit, as
# "crate version source" lines. An exit here ends the script too, through
# set -e on the assignment.
theirs_lock=$(curl -fsSL "$raw/$sha/Cargo.lock")
pins=$(for crate in $crates; do
  theirs=$(printf '%s\n' "$theirs_lock" | packages "$crate")
  if [ "$(printf '%s' "$theirs" | grep -c .)" != 1 ]; then
    echo "track-rho-ui: rho-ui's Cargo.lock at $sha has no single $crate:" >&2
    printf '%s\n' "${theirs:-none}" | sed 's/^/  /' >&2
    exit 1
  fi
  echo "$crate $theirs"
done)

track() (
cd "$1"

# Ours is the last section of Cargo.toml, from its marker comment on:
# drop it, then write it again from rho-ui's.
marker="# rho's crates as rho-ui patches them"
tmp=$(mktemp)
awk -v marker="$marker" 'index($0, marker) == 1 { exit } { print }' Cargo.toml > "$tmp"
# No blank lines left at the end.
printf '%s\n' "$(cat "$tmp")" > "$tmp.trimmed"
if [ -n "$patch" ]; then
  cat >> "$tmp.trimmed" <<EOF

$marker at the commit Cargo.lock
# resolves rho-ui-core to, or two copies of a crate collide; gone when
# rho-ui has none. Don't edit it by hand: scripts/track-rho-ui.sh copies it.
[patch.crates-io]
$patch
EOF
fi
cat "$tmp.trimmed" > Cargo.toml
rm -f "$tmp" "$tmp.trimmed"

[ -f Cargo.lock ] || cargo generate-lockfile
cargo update -p rho-ui-core --precise "$sha"
while read -r crate version source; do
  case $source in
    git+*) precise=${source##*#} ;; # the commit, as a patch from git names it
    *) precise=$version ;;
  esac
  cargo update -p "$crate" --precise "$precise"
done <<<"$pins"

locked=$(packages rho-ui-core < Cargo.lock)
locked=${locked##*#}
if [ "$locked" != "$sha" ]; then
  echo "track-rho-ui: Cargo.lock has rho-ui ${locked:-nothing}, not $sha" >&2
  exit 1
fi
# A rho crate from crates.io that isn't in $crates would take the newest
# release, not rho-ui's.
unpinned=$(awk -v crates=" $crates " '
  /^\[/ { package = ($0 == "[[package]]"); name = ""; next }
  package && /^name = "rho-/ { name = $3; gsub(/"/, "", name) }
  package && name != "" && /^source = "registry\+/ && index(crates, " " name " ") == 0 { print name }
' Cargo.lock)
if [ -n "$unpinned" ]; then
  echo "track-rho-ui: add to the script's crates, so they lock as rho-ui's do:" >&2
  printf '%s\n' "$unpinned" | sed 's/^/  /' >&2
  exit 1
fi
echo "rho-ui $branch at $sha; as rho-ui locks them:"
while read -r crate version source; do
  ours=$(packages "$crate" < Cargo.lock)
  if [ "$ours" != "$version $source" ]; then
    echo "track-rho-ui: Cargo.lock has $crate ${ours:-nothing}, rho-ui's has $version $source" >&2
    exit 1
  fi
  echo "  $crate $ours"
done <<<"$pins"
)

track .
track nsh
