#!/bin/bash
# Adds the standard install and update notes to a GitHub release, unless its
# notes already have an "## Install" section. Used by the release workflow.
# Usage: scripts/release-notes.sh v1.2.3   (needs GH_TOKEN and GITHUB_REPOSITORY)
set -euo pipefail
TAG="$1"
VERSION="${TAG#v}"
BODY="$(gh release view "$TAG" --repo "$GITHUB_REPOSITORY" --json body --jq .body)"
if printf '%s' "$BODY" | grep -q "^## Install"; then
  echo "Release notes already have an Install section."
  exit 0
fi
NOTES="$(mktemp)"
printf '%s\n\n' "$BODY" > "$NOTES"
sed "s/{{VERSION}}/$VERSION/g" "$(dirname "$0")/../Distribution/release-notes-footer.md" >> "$NOTES"
gh release edit "$TAG" --repo "$GITHUB_REPOSITORY" --notes-file "$NOTES"
echo "Added the install notes."
