#!/usr/bin/env bash
# The release bump: write host/VERSION, stamp the waiting updates, regenerate
# CHANGELOG.md, and stage the bump commit.
#
#   ./scripts/bump-version.sh 2.4.1
#
# It refuses a version with no waiting update in changelog/updates/, because
# those updates are the release notes. It stages host/VERSION, CHANGELOG.md and
# changelog/updates/ and nothing else. Commit them as "chore: bump to X.Y.Z".
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

die() { echo "error: $*" >&2; exit 1; }

VERSION="${1:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]\.[0-9]$ ]] \
  || die "usage: $0 X.Y.Z (minor and patch are single digits, see AGENTS.md)"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "tag v$VERSION already exists"
grep -q "^## ${VERSION//./\\.} " changelog/legacy.md && die "$VERSION is already in changelog/legacy.md"

node vendor/factory/changelog.mjs --check
node vendor/factory/changelog.mjs --notes next >/dev/null \
  || die "no waiting update in changelog/updates/. Write the updates before the bump."

printf '%s\n' "$VERSION" > host/VERSION
node vendor/factory/changelog.mjs --stamp "$VERSION"
node scripts/changelog.mjs
./scripts/version-env.sh --write-xcconfig >/dev/null
./scripts/changelog-section.sh "$VERSION" >/dev/null

git add host/VERSION CHANGELOG.md changelog/updates
echo
echo "Staged the $VERSION bump. Commit it: git commit -m \"chore: bump to $VERSION\""
