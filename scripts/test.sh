#!/bin/bash
# This suite never calls a model, installs a plug-in or opens an audio device.
set -euo pipefail
cd "$(dirname "$0")/.."
build="${BUILD_DIR:-$PWD/build}"
export BUILD_DIR="$(cd "$build" && pwd -P)"
plugin="$BUILD_DIR/dist/SYNTHALL.vst3"
[[ -f "$plugin/Contents/MacOS/SYNTHALL" ]] || { echo "Run ./scripts/build.sh first."; exit 1; }
codesign --deep --strict --verify "$plugin"
for binary in "$plugin/Contents/MacOS/SYNTHALL" "$plugin/Contents/Helpers/synthall-worker" \
  "$plugin/Contents/Helpers/SYNTHALL Capture.app/Contents/MacOS/Capture"; do
  [[ "$(lipo -archs "$binary")" == arm64 ]]
done
"$BUILD_DIR/bin/Release/moduleinfotool" -validate -path "$plugin"
"$BUILD_DIR/bin/Release/validator" "$plugin" > "$BUILD_DIR/validator.log" 2>&1 || {
  tail -80 "$BUILD_DIR/validator.log"
  exit 1
}
grep 'Result:' "$BUILD_DIR/validator.log"
if grep -E '^ERROR:' "$BUILD_DIR/validator.log"; then exit 1; fi
"$BUILD_DIR/synthall-host" "$plugin" test
python3 tests/offline.py
python3 tests/sound.py
python3 tests/design.py
python3 tests/decisions.py
if [[ "${GUI_TESTS:-0}" == 1 ]]; then
  cmake --build "$BUILD_DIR" --target capture-test capture-fixture --parallel "${JOBS:-6}"
  scripts/test-capture.sh "$BUILD_DIR"
  qa="$(mktemp -d "$BUILD_DIR/ui.XXXXXXXX")"
  mkdir -p "$qa/home"
  CFFIXED_USER_HOME="$qa/home" HOME="$qa/home" "$BUILD_DIR/synthall-host" "$plugin" window "$qa"
  CFFIXED_USER_HOME="$qa/home" HOME="$qa/home" "$BUILD_DIR/synthall-host" "$plugin" library "$qa"
fi
