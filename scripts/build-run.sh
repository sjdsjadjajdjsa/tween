#!/bin/zsh
# Builds Tween (Release) and relaunches it, so nobody has to remember the
# DEVELOPER_DIR / DerivedData dance. Pass --no-run to only build.
#   scripts/build-run.sh
#   scripts/build-run.sh --no-run
set -u
cd "$(dirname "$0")/.." || exit 1

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# Xcode's own `metal` shortcut can lose track of the downloaded Metal Toolchain (it did after a restart on
# 2026-12-09, though the toolchain was installed and worked). Naming the toolchain sends the build to it directly.
if [[ -z ${TOOLCHAINS:-} ]] && \
   ! "$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin/metal" --version >/dev/null 2>&1; then
    metal_id=$(xcodebuild -showComponent MetalToolchain -json 2>/dev/null | sed -n 's/.*"toolchainIdentifier" : "\(.*\)".*/\1/p')
    [[ -n $metal_id ]] && export TOOLCHAINS=$metal_id
fi

# The signing team is yours, not the project's: it lives in scripts/local.env (git-ignored) if set.
team_args=()
local_env="$(cd "$(dirname "$0")" && pwd)/local.env"
if [[ -f $local_env ]]; then
    source "$local_env"
    [[ -n ${DEVELOPMENT_TEAM:-} ]] && team_args=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM")
fi

echo "Building…"
if ! build=$(xcodebuild -project Tween.xcodeproj -scheme Tween -configuration Release \
        -allowProvisioningUpdates "${team_args[@]}" build 2>&1); then
    print -r -- "$build" | grep -E "error:|BUILD FAILED" | head -30
    exit 1
fi
print -r -- "$build" | grep -E "^(\*\* BUILD|.*warning: .*Tween/)" | head -10

app=$(ls -d "$HOME"/Library/Developer/Xcode/DerivedData/Tween-*/Build/Products/Release/Tween.app 2>/dev/null | head -1)
if [[ -z $app ]]; then
    echo "Couldn't find the built app in DerivedData."
    exit 1
fi

# Keep a real copy in /Applications, so Tween is always the same app wherever it is opened from.
if [[ -w /Applications ]]; then
    rm -rf /Applications/Tween.app
    # ...and only there: the build's own copy is removed, so Spotlight finds one Tween, not two.
    # The next build puts it back in seconds (the compiled code is kept).
    ditto "$app" /Applications/Tween.app && rm -rf "$app" && app=/Applications/Tween.app
fi

if [[ ${1:-} == --no-run ]]; then
    echo "Built $app"
    exit 0
fi

# A sheet can make the AppleScript quit come back as "user canceled", so wait for it to go
# and fall back to a plain terminate signal.
osascript -e 'tell application id "io.github.sjdsjadjajdjsa.tween" to quit' 2>/dev/null
for _ in {1..15}; do pgrep -f "Tween.app/Contents/MacOS/Tween" >/dev/null || break; sleep 0.2; done
if pgrep -f "Tween.app/Contents/MacOS/Tween" >/dev/null; then
    pkill -TERM -f "Tween.app/Contents/MacOS/Tween" 2>/dev/null
    sleep 1
fi
open "$app"
echo "Running $app"
