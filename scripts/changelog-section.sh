#!/usr/bin/env bash
# Print the release notes for a version, or fail if it has none.
#
#   ./scripts/changelog-section.sh            # notes for host/VERSION
#   ./scripts/changelog-section.sh 1.0.9      # notes for a specific version
#
# One source of truth for the callers that must agree: cut-release.sh gates a
# local tag on this, the Release workflow gates an automatic tag on it and uses
# the output as the GitHub Release body and the Sparkle notes, and
# write-update-feed.sh puts it in docs/latest.json.
#
# A version from before the changelog standard comes from the frozen
# changelog/legacy.md. Every later version comes from the house tool
# (vendor/factory/changelog.mjs --notes), which fails when no update in
# changelog/updates/ carries that version. CHANGELOG.md is generated from the
# same two sources by scripts/changelog.mjs.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LEGACY="$ROOT/changelog/legacy.md"

VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  # shellcheck source=version-env.sh
  source "$ROOT/scripts/version-env.sh"
  VERSION="$HEADROOM_VERSION"
fi

[[ -f "$LEGACY" ]] || { echo "error: missing $LEGACY" >&2; exit 1; }

if ! grep -q "^## ${VERSION//./\\.} " "$LEGACY"; then
  # Released after the standard: the notes are the update files.
  node "$ROOT/vendor/factory/changelog.mjs" --notes "$VERSION"
  exit
fi

# From "## <version>" up to (not including) the next "## " heading. The version
# is matched literally — 1.0.1 must not match the 1.0.10 heading.
SECTION="$(awk -v want="$VERSION" '
  /^## / {
    if (found) exit
    line = $0
    sub(/^## /, "", line)
    split(line, parts, / /)
    if (parts[1] == want) { found = 1; next }
    next
  }
  found { print }
' "$LEGACY")"

# Strip leading/trailing blank lines.
SECTION="$(printf '%s\n' "$SECTION" | sed -e '/./,$!d' | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')"

if [[ -z "$SECTION" ]]; then
  echo "error: changelog/legacy.md has no '## $VERSION' section (or it is empty)" >&2
  exit 1
fi

printf '%s\n' "$SECTION"
