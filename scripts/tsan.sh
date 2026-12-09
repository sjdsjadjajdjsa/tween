#!/bin/zsh
# Builds a Thread Sanitizer copy of Tween: it stops with a report the moment two threads touch the same
# memory unsafely (the kind of bug that crashes once a week and never in testing).
#
# It is a CHECK build, never for normal play: it runs several times slower, so delay numbers from it mean
# nothing. It goes to build/tsan, never to /Applications, and is never opened by this script.
#
#   zsh scripts/tsan.sh
# Then, with your own Tween closed (one app can use the capture card at a time):
#   build/tsan/Build/Products/Debug/Tween.app/Contents/MacOS/Tween 2>&1 | tee Diagnostics/tsan.log
# Play for a few minutes, switch methods, record a clip, quit. Any "WARNING: ThreadSanitizer" in the log
# is a real bug with both stack traces.
set -u
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

team_args=()
local_env="$(cd "$(dirname "$0")" && pwd)/local.env"
if [[ -f $local_env ]]; then
    source "$local_env"
    [[ -n ${DEVELOPMENT_TEAM:-} ]] && team_args=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM")
fi

echo "Building Tween with Thread Sanitizer…"
if ! build=$(xcodebuild -project Tween.xcodeproj -scheme Tween -configuration Debug \
        -derivedDataPath build/tsan -enableThreadSanitizer YES \
        -allowProvisioningUpdates "${team_args[@]}" build 2>&1); then
    print -r -- "$build" | grep -E "error:|BUILD FAILED" | head -30
    exit 1
fi
echo "Built build/tsan/Build/Products/Debug/Tween.app (not opened). See the top of this script for how to run it."
