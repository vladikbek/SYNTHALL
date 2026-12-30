#!/bin/bash
# Launch the fixture from a separate private tree. It cannot activate a microphone.
set -euo pipefail
cd "$(dirname "$0")/.."
build="${1:?Supply the build directory}"
dest="$build/capture-test-tree"
app="$dest/Helpers/SYNTHALL Capture.app"
mkdir -p "$app/Contents/MacOS"
cp "$build/capture-test" "$dest/"
cp "$build/capture-fixture" "$app/Contents/MacOS/Capture"
cp resources/Capture.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string audio.synthall.capture.fixture "$app/Contents/Info.plist"
codesign --force --sign - "$app"
"$dest/capture-test"
