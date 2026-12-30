#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD"
mkdir -p build Vendor
tmp=$(mktemp -d "$base/build/aria.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
archive="$tmp/aria.tar.xz"
curl -fL --retry 3 -o "$archive" https://github.com/aria2/aria2/releases/download/release-1.37.0/aria2-1.37.0.tar.xz
echo "60a420ad7085eb616cb6e2bdf0a7206d68ff3d37fb5a956dc44242eb2f79b66b  $archive" | shasum -a 256 -c -
args=()
for sdk in iphoneos iphonesimulator; do
  dir="$tmp/$sdk"
  mkdir -p "$dir/include/aria2"
  tar xf "$archive" -C "$dir" --strip-components 1
  python3 Scripts/prepare-aria.py "$dir"
  target=arm64-apple-ios26.0
  if [[ "$sdk" == iphonesimulator ]]; then target="$target-simulator"; fi
  sys=$(xcrun --sdk "$sdk" --show-sdk-path)
  (
    cd "$dir"
    export SDKROOT="$sys"
    export CC="$(xcrun --sdk "$sdk" -f clang)" CXX="$(xcrun --sdk "$sdk" -f clang++)"
    export AR="$(xcrun -f ar)" RANLIB="$(xcrun -f ranlib)" NM="$(xcrun -f nm)"
    export CFLAGS="-target $target -isysroot $sys -O2"
    export CXXFLAGS="$CFLAGS -std=c++17 -DCIPHER_NO_DHPARAM -Wno-deprecated-declarations"
    export LDFLAGS="-target $target -isysroot $sys"
    export PKG_CONFIG_PATH= PKG_CONFIG_LIBDIR="$dir/empty"
    export LIBXML2_CFLAGS="-I$sys/usr/include/libxml2" LIBXML2_LIBS="-lxml2"
    export ZLIB_CFLAGS="-I$sys/usr/include" ZLIB_LIBS="-lz"
    export ac_cv_func_fork=no ac_cv_func_vfork=no ac_cv_func_daemon=yes
    ./configure --build="$(uname -m)-apple-darwin$(uname -r)" --host=aarch64-apple-darwin \
      --enable-static --disable-shared --enable-libaria2 --enable-bittorrent --disable-nls \
      --with-appletls --with-libxml2 --with-libz --without-openssl --without-gnutls \
      --without-libgcrypt --without-libnettle --without-libgmp --without-libssh2 \
      --without-libcares --without-libexpat --without-sqlite3 --without-libuv \
      --disable-metalink --disable-websocket
    make -C lib -j4
    make -C src -j4 libaria2.la
    cp src/.libs/libaria2.a .
    cp src/includes/aria2/aria2.h include/aria2/
    xcrun lipo -verify_arch arm64 libaria2.a
    xcrun nm -u libaria2.a > undefined.txt
    if grep -E ' _(fork|vfork|daemon|exec[a-z]*|posix_spawnp?|system|popen)$' undefined.txt; then exit 1; fi
    xcrun --sdk "$sdk" clang++ -target "$target" -std=c++17 -Iinclude \
      -c "$base/Nagi/Bridge/NagiAria.mm" -o bridge.o
    xcrun --sdk "$sdk" swiftc -target "$target" -swift-version 6 -parse-as-library \
      -import-objc-header "$base/Nagi/Bridge/NagiAria.h" -emit-library \
      "$base/Nagi/Engines/DownloadEngine.swift" "$base/Nagi/Bridge/Aria2DownloadEngine.swift" \
      bridge.o libaria2.a -lc++ -lz -lxml2 -framework Security -framework CoreFoundation \
      -framework SystemConfiguration -o libLinkCheck.dylib
  )
  args+=(-library "$dir/libaria2.a" -headers "$dir/include")
done
xcodebuild -create-xcframework "${args[@]}" -output "$tmp/Aria2.xcframework"
ditto "$tmp/Aria2.xcframework" "$base/Vendor/Aria2.xcframework"
