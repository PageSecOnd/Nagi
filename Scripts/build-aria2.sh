#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD"
mkdir -p build
tmp=$(mktemp -d "$base/build/aria.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
out="$base/build/aria2-device"
mkdir -p "$out/include/aria2"
tag=v1.37.0-motrix.30
curl -fL --retry 3 "https://codeload.github.com/motrixapp/aria2/tar.gz/refs/tags/$tag" -o "$out/motrix.tar.gz"
echo "e462f91cb88e7f92d9841672c718df4efb6196dda5409487895d73cd620c5c8c  $out/motrix.tar.gz" | shasum -a 256 -c -
tar xzf "$out/motrix.tar.gz" -C "$tmp" --strip-components 1
python3 Scripts/prepare-aria.py "$tmp"
cd "$tmp"
export HOMEBREW_NO_AUTO_UPDATE=1
for dep in autoconf automake libtool gettext pkgconf; do
  if ! brew list --versions "$dep" >/dev/null; then brew install "$dep"; fi
done
export PATH="$(brew --prefix gettext)/bin:$(brew --prefix libtool)/libexec/gnubin:$PATH"
export ACLOCAL_PATH="$(brew --prefix gettext)/share/aclocal:$(brew --prefix)/share/aclocal"
autoreconf -fi
sys=$(xcrun --sdk iphoneos --show-sdk-path)
export SDKROOT="$sys"
export CC="$(xcrun --sdk iphoneos -f clang)" CXX="$(xcrun --sdk iphoneos -f clang++)"
export AR="$(xcrun -f ar)" RANLIB="$(xcrun -f ranlib)" NM="$(xcrun -f nm)"
export CFLAGS="-target arm64-apple-ios26.0 -isysroot $sys -O2 -ffunction-sections -fdata-sections"
export CXXFLAGS="$CFLAGS -std=c++17 -DCIPHER_NO_DHPARAM -Wno-deprecated-declarations"
export LDFLAGS="-target arm64-apple-ios26.0 -isysroot $sys"
export PKG_CONFIG_PATH= PKG_CONFIG_LIBDIR="$tmp/empty"
export LIBXML2_CFLAGS="-I$sys/usr/include/libxml2" LIBXML2_LIBS="-lxml2"
export ZLIB_CFLAGS="-I$sys/usr/include" ZLIB_LIBS="-lz"
export ac_cv_func_fork=no ac_cv_func_vfork=no ac_cv_func_daemon=yes
./configure --build="$(uname -m)-apple-darwin$(uname -r)" --host=aarch64-apple-darwin \
  --enable-static --disable-shared --enable-libaria2 --enable-bittorrent --disable-nls \
  --with-appletls --with-libxml2 --with-libz --without-openssl --without-gnutls \
  --without-libgcrypt --without-libnettle --without-libgmp --without-libssh2 \
  --without-libcares --without-libexpat --without-sqlite3 --without-libuv \
  --disable-metalink --disable-websocket
grep -q '^#define HAVE_APPLETLS 1' config.h
grep -q '^#define ENABLE_BITTORRENT 1' config.h
make -C lib -j4 V=0
make -C src -j4 V=0 libaria2.la
lib=src/.libs/libaria2.a
xcrun lipo "$lib" -verify_arch arm64
xcrun nm -u "$lib" > undefined.txt
if grep -E ' _(fork|vfork|daemon|exec[a-z]*|posix_spawnp?|system|popen)$' undefined.txt; then exit 1; fi
cp src/includes/aria2/aria2.h "$out/include/aria2/"
cp COPYING LICENSE.OpenSSL "$out/"
cp "$lib" "$out/libaria2.a"
(cd "$out" && shasum -a 256 libaria2.a include/aria2/aria2.h motrix.tar.gz > checksums)
