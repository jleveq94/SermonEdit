#!/bin/bash
# Builds SermonEdit.app and packs it into build/SermonEdit-<version>.dmg, with the
# Read Me, Companion button images, logos and licences alongside the app.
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

# Everything else people need, next to the app.
cp "Distribution/Read Me.txt" "$STAGE/Read Me.txt"
mkdir -p "$STAGE/Companion Buttons" "$STAGE/Logos" "$STAGE/Licenses"
cp Branding/companion/*.png "$STAGE/Companion Buttons/"
cp Branding/companion/README.txt "$STAGE/Companion Buttons/How to use.txt"
cp Branding/*.svg Branding/*.png "$STAGE/Logos/"
cp Sources/CLame/COPYING.LGPL "$STAGE/Licenses/LAME (MP3 encoder) - LGPL.txt"
cp Resources/Fonts/OFL-CormorantGaramond.txt "$STAGE/Licenses/Cormorant Garamond font - OFL.txt"
rm -f "$DMG"
hdiutil create -volname "SermonEdit ${VERSION}" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

echo "✓ Made $DMG"
