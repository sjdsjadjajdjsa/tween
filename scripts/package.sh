#!/bin/zsh
# Builds a Release Tween and wraps it in a drag-to-Applications disk image, laid out with the Tween mark
# and the one instruction a new user needs (the first-launch approval).
#
# There is no Apple Developer ID behind this project, so the app cannot be notarised: it is signed ad-hoc,
# and macOS asks for one "Open Anyway" per download. The README says so plainly.
#
# Builds into build/package, so packaging never touches the Tween in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(grep -m1 MARKETING_VERSION Tween.xcodeproj/project.pbxproj | sed 's/[^0-9.]//g')
echo "Building Tween $VERSION…"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
    xcodebuild -project Tween.xcodeproj -scheme Tween -configuration Release \
    -derivedDataPath build/package \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
    build >/dev/null

APP=build/package/Build/Products/Release/Tween.app
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

STAGE=build/dmg
VOL=Tween
rm -rf "$STAGE"; mkdir -p "$STAGE" dist
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

RW=build/Tween-rw.dmg
rm -f "$RW"
hdiutil create -volname "$VOL" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov -quiet "$RW"
MOUNT=/Volumes/$VOL
hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
# No -nobrowse here on purpose: Finder ignores window settings for uncharted, unbrowsable volumes, which
# is exactly how a styled DMG silently ships with the default layout.
hdiutil attach "$RW" -readwrite -mountpoint "$MOUNT" -quiet
mkdir -p "$MOUNT/.background"
cp .github/assets/dmg/bg.png .github/assets/dmg/bg@2x.png "$MOUNT/.background/"

# Finder owns the window's appearance; its AppleScript is granted once per machine. If it is refused or
# takes too long, the DMG still ships - just without the arranged icons.
if ! timeout 25 osascript <<'APPLESCRIPT'; then echo "note: Finder layout skipped (permission); DMG still built"; fi
tell application "Finder"
    tell disk "Tween"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {240, 160, 840, 600}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 120
        set background picture of theViewOptions to file ".background:bg.png"
        set position of item "Tween.app" of container window to {150, 190}
        set position of item "Applications" of container window to {450, 190}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT

sync
hdiutil detach "$MOUNT" -quiet

DMG="dist/Tween-$VERSION.dmg"
rm -f "$DMG"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" -quiet
rm -f "$RW"

echo
echo "Built $DMG"
echo "signature: $(codesign -dv "$APP" 2>&1 | grep -m1 'Signature' | cut -d= -f2)"
echo "size: $(du -h "$DMG" | cut -f1)  sha256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo
echo "Install: open the DMG, drag Tween to Applications, then System Settings -> Privacy & Security -> Open Anyway."
