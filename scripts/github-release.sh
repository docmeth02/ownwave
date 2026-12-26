#!/bin/bash
# Publishes a build on GitHub once scripts/release.sh has made it and main is
# pushed: the tag build-<n> on the bump commit, the build's CHANGELOG.md entry
# as the text and the notarized Mac app from dist/ as the download.
#
#   scripts/github-release.sh         the build of main's last bump
#   scripts/github-release.sh <n>     that build

set -euo pipefail
cd "$(dirname "$0")/.."
remote=docmeth02
project=Ownwave.xcodeproj/project.pbxproj

fail() { echo "github-release: $*" >&2; exit 1; }

build=${1:-$(grep -m1 -o 'CURRENT_PROJECT_VERSION = [0-9]*' "$project" | grep -o '[0-9]*$')}
version=$(grep -m1 -o 'MARKETING_VERSION = [0-9.]*' "$project" | grep -o '[0-9.]*$')
commit=$(git log -1 --format=%H --fixed-strings --grep="bump build number to $build" main)
[[ -n "$commit" ]] || fail "main has no bump commit for build $build"
download="dist/Ownwave-$version-$build-mac.zip"
[[ -f "$download" ]] || fail "$download is missing; scripts/release.sh writes it"

# The entry's lines, without its heading and the blank lines around them.
notes=$(awk -v h="## Build $build" \
  '$0 == h { on = 1; next } /^## / { on = 0 } on && (seen || NF) { seen = 1; print }' CHANGELOG.md)
[[ -n "$notes" ]] || fail "CHANGELOG.md has no entry \"## Build $build\""

git fetch -q "$remote" main || fail "cannot reach $remote"
git merge-base --is-ancestor "$commit" "$remote/main" \
  || fail "build $build's commit is not on $remote/main yet; push main first"
repo=$(git remote get-url "$remote" | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')

gh release create "build-$build" "$download" --repo "$repo" --target "$commit" \
  --title "Ownwave $version ($build)" --notes "$notes"
