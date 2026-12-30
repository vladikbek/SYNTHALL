#!/bin/bash
# Stage and inspect both installation paths. This never invokes installation.
set -euo pipefail
cd "$(dirname "$0")/.."
build="${BUILD_DIR:-$PWD/build}"
build="$(cd "$build" && pwd -P)"
dist="$build/dist"
plugin="$dist/SYNTHALL.vst3"
version="$(plutil -extract CFBundleShortVersionString raw "$plugin/Contents/Info.plist")"
name="SYNTHALL-$version-macOS-arm64"
stage="$(mktemp -d "$build/package.XXXXXXXX")"
mkdir -p "$stage/root" "$stage/Resources" "$stage/unpacked"
cp resources/installer/*.html "$stage/Resources/"
ditto --norsrc --noextattr --noacl "$plugin" "$stage/root/SYNTHALL.vst3"
codesign --verify --deep --strict "$stage/root/SYNTHALL.vst3"
pkgbuild --analyze --root "$stage/root" "$stage/components.plist"
python3 - "$stage/components.plist" <<'PY'
import plistlib
from pathlib import Path
import sys
path=Path(sys.argv[1])
items=plistlib.loads(path.read_bytes())
def configure(item):
    item["BundleIsRelocatable"]=False
    item["BundleOverwriteAction"]="upgrade"
    item["BundleHasStrictIdentifier"]=True
    for child in item.get("ChildBundles",[]): configure(child)
for item in items: configure(item)
path.write_bytes(plistlib.dumps(items))
PY
pkgbuild --root "$stage/root" --identifier audio.synthall.instrument --version "$version" \
  --component-plist "$stage/components.plist" --install-location /Library/Audio/Plug-Ins/VST3 \
  --ownership recommended "$stage/Instrument.pkg"
productbuild --distribution resources/Distribution.xml --resources "$stage/Resources" \
  --package-path "$stage" "$dist/$name.pkg"
(cd "$stage/root" && COPYFILE_DISABLE=1 /usr/bin/zip -qrX "$stage/$name.zip" SYNTHALL.vst3)
cp "$stage/$name.zip" "$dist/"
pkgutil --expand-full "$dist/$name.pkg" "$stage/expanded"
ditto -x -k "$dist/$name.zip" "$stage/unpacked"
for tree in "$stage/expanded/Instrument.pkg/Payload" "$stage/unpacked"; do
  path="$tree/SYNTHALL.vst3"
  codesign --verify --deep --strict "$path"
  diff -qr "$plugin" "$path"
  "$build/bin/Release/moduleinfotool" -validate -path "$path"
  "$build/synthall-host" "$path" test
done
(cd "$dist" && shasum -a 256 "$name.pkg" "$name.zip" > SHA256SUMS.txt)
echo "Package verification passed"
