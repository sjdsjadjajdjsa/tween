#!/bin/zsh
# Runs Tween's logic tests (Tests/main.swift) against the app's real source files.
# Nothing here opens the capture card, starts the model or touches Tween's own settings.
#   zsh scripts/test.sh
set -u
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

# The shaders, for the recording colour test.
for f in Tween/*.metal; do
    xcrun -sdk macosx metal -c "$f" -o "$out/$(basename "$f" .metal).air" || exit 1
done
xcrun -sdk macosx metallib "$out"/*.air -o "$out/Tween.metallib" || exit 1

# Every app source except the @main entry point, plus the tests.
sources=(${(f)"$(ls Tween/*.swift | grep -v '/TweenApp.swift$')"})
if ! xcrun swiftc -swift-version 5 -target arm64-apple-macos26.0 -O -o "$out/TweenTests" \
        "${sources[@]}" Tests/main.swift 2>"$out/build.log"; then
    grep -E "error:" "$out/build.log" | head -20
    exit 1
fi
"$out/TweenTests" "$out/Tween.metallib"
