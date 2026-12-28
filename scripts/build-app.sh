#!/bin/bash
# Builds SermonEdit.app into ./build (Apple Silicon).
# Usage:  ./scripts/build-app.sh            (then open build/SermonEdit.app)
#         ./scripts/build-app.sh --install  (also copies it to /Applications)
set -euo pipefail
cd "$(dirname "$0")/.."

echo "› Building (release)…"
swift build -c release --arch arm64

BIN="$(swift build -c release --arch arm64 --show-bin-path)/SermonEdit"
APP="build/SermonEdit.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SermonEdit"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Brand fonts (Marcellus, Josefin Sans; SIL Open Font License), registered at launch.
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"

# Ad-hoc signature, no hardened runtime: lets the app load Waves and other
# third-party Audio Unit plugins inside the app.
codesign --force --sign - "$APP"

echo "✓ Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/SermonEdit.app
  cp -R "$APP" /Applications/
  touch /Applications/SermonEdit.app   # nudge Finder/Dock to pick up the icon
  echo "✓ Installed to /Applications/SermonEdit.app"
fi
