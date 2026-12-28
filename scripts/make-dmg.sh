#!/bin/bash
# Builds SermonEdit.app and packs it into build/SermonEdit-<version>.dmg.
# The version comes from Resources/Info.plist (CFBundleShortVersionString).
# Usage:  ./scripts/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
DMG="build/SermonEdit-${VERSION}.dmg"

./scripts/build-app.sh

echo "› Making ${DMG}…"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R build/SermonEdit.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"      # drag-to-install shortcut
rm -f "$DMG"
hdiutil create -volname "SermonEdit ${VERSION}" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

echo "✓ Made $DMG"
