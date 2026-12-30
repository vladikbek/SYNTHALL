#!/bin/bash
# Build a static arm64 interpreter. Never install it into the system.
set -euo pipefail
[[ "$(uname -m)" == arm64 ]] || exit 1
dir="${1:?Supply a build directory}"
mkdir -p "$dir"
cd "$dir"
dir="$(pwd -P)"
version=3.14.11
archive="Python-$version.tar.xz"
if [[ ! -f $archive ]]; then
  curl -fL --retry 3 "https://www.python.org/ftp/python/$version/$archive" -o "$archive"
fi
echo "700b6544c39dab58dcde2d9358e77a3408995aa1bf9fa6eb51105432fe4e6335  $archive" | shasum -a 256 -c -
[[ -d Python-$version ]] || tar -xJf "$archive"
cd "Python-$version"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export MACOSX_DEPLOYMENT_TARGET=13.0
if [[ ! -f Makefile ]]; then
  cat > Modules/Setup.local <<'BUILTINS'
*static*
array arraymodule.c
_bisect _bisectmodule.c
_json _json.c
_random _randommodule.c
_struct _struct.c
math mathmodule.c
cmath cmathmodule.c
binascii binascii.c
zlib zlibmodule.c -lz
fcntl fcntlmodule.c
_posixsubprocess _posixsubprocess.c
resource resource.c
select selectmodule.c
BUILTINS
  CFLAGS="-O2 -g0 -ffile-prefix-map=$dir=/build" ./configure --without-ensurepip --disable-test-modules --with-pkg-config=no
fi
make -j"${JOBS:-6}" libpython3.14.a
archs="$(lipo -archs libpython3.14.a)"
[[ "$archs" == arm64 ]]
