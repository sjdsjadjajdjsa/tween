#!/bin/zsh
# Builds a Release Tween and packages it for people who don't build it themselves.
#
# There is no Apple Developer account behind this project, so the app is ad-hoc signed (-) rather than
# signed with a Developer ID and notarised. macOS will therefore refuse the first launch until the user
# approves it once in System Settings -> Privacy & Security -> "Open Anyway". That is the whole cost of
# skipping the $99: one dialog, exactly once per download.
#
#   scripts/package.sh            # -> dist/Tween-<version>.zip
set -u
cd "$(dirname "$0")/.." || exit 1

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

echo "Building…"
if ! xcodebuild -project Tween.xcodeproj -scheme Tween -configuration Release \
        -derivedDataPath build/package \
        CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
        DEVELOPMENT_TEAM="" build >/tmp/tween-package.log 2>&1; then
    grep -E "error:" /tmp/tween-package.log | head -10
    exit 1
fi

app="build/package/Build/Products/Release/Tween.app"
[[ -d $app ]] || { echo "No app produced."; exit 1; }

codesign --force --deep --sign - "$app" || exit 1
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
name="Tween-$version.zip"
mkdir -p dist
rm -f "dist/$name"
ditto -c -k --keepParent "$app" "dist/$name"

echo
echo "Built dist/$name"
codesign --verify --deep --strict "$app" && echo "signature: valid (ad-hoc)"
echo "size: $(du -h "dist/$name" | cut -f1)   sha256: $(shasum -a 256 "dist/$name" | cut -d' ' -f1)"
echo
echo "First launch on another Mac: double-click, then System Settings -> Privacy & Security -> Open Anyway."
