#!/bin/zsh
# Builds a Release Tween, signs it ad-hoc, and wraps it in a drag-to-Applications DMG.
#
# There is no Apple Developer ID behind this project, so the app cannot be notarised. Ad-hoc signing plus
# a one-time "Open Anyway" in System Settings is the honest alternative - the README says so plainly.
#
# Builds into build/package, so a packaged DMG never touches the Tween in /Applications.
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
rm -rf "$STAGE"; mkdir -p "$STAGE" dist
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

DMG="dist/Tween-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "Tween" -srcfolder "$STAGE" -ov -format UDZO -quiet "$DMG"

echo
echo "Built $DMG"
echo "signature: $(codesign -dv "$APP" 2>&1 | grep -m1 'Signature' | cut -d= -f2)"
echo "size: $(du -h "$DMG" | cut -f1)  sha256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo
echo "Install: open the DMG, drag Tween to Applications, then System Settings -> Privacy & Security -> Open Anyway."
