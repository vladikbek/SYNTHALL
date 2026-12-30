#!/bin/bash
# Build an arm64 VST3 in a private staging directory. No installation or host changes.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)-$(uname -m)" == Darwin-arm64 ]] || { echo "Requires Apple silicon."; exit 1; }
for tool in python3 cmake xcrun git curl shasum codesign; do
  command -v "$tool" >/dev/null || { echo "Missing: $tool"; exit 1; }
done
build="${BUILD_DIR:-$PWD/build}"
deps="${DEPS_DIR:-$PWD/.deps}"
mkdir -p "$build" "$deps"
build="$(cd "$build" && pwd -P)"
deps="$(cd "$deps" && pwd -P)"
sdk="${VST3_SDK:-$deps/vst3sdk}"
if [[ -z "${VST3_SDK:-}" ]]; then scripts/sdk.sh "$sdk"; fi
[[ -f "$sdk/CMakeLists.txt" ]] || { echo "Missing Steinberg SDK"; exit 1; }
if [[ ! -e "$deps/Python-3.14.11/libpython3.14.a" ]]; then
  scripts/runtime.sh "$deps" > "$build/interpreter.log" 2>&1 || { tail -30 "$build/interpreter.log"; exit 1; }
fi
cmake -S . -B "$build" -DCMAKE_BUILD_TYPE=Release -DVST3_SDK="$sdk" -DPY_SOURCE="$deps/Python-3.14.11"
cmake --build "$build" --parallel "${JOBS:-6}" --target SYNTHALL synthall-worker Capture validator moduleinfotool synthall-host
scripts/bundle.sh "$build" "$deps" "$sdk"
echo "$build/dist/SYNTHALL.vst3"
