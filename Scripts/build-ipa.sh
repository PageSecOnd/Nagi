#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo 'macOS and Xcode 26+ required' >&2; exit 1; }
xcodebuild -version
sdk=$(xcrun --sdk iphoneos --show-sdk-version)
echo "iOS SDK $sdk"
[[ "${sdk%%.*}" -ge 26 ]]
gen=build/tools/xcodegen/bin/xcodegen
if [[ "${1:-}" != --prepared ]]; then
  [[ -x "$gen" ]] || bash Scripts/install-xcodegen.sh
  bash Scripts/generate.sh
  bash Scripts/build-aria2.sh
fi
(cd build/aria2-device && shasum -a 256 -c checksums)
root="$PWD/build"
work=$(mktemp -d "$root/package.XXXXXX")
trap 'rm -rf "$work"' EXIT
xcodebuild -project Nagi.xcodeproj -scheme Nagi -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$root/device" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" clean build
app="$root/device/Build/Products/Release-iphoneos/Nagi.app"
test -d "$app"
plutil -lint "$app/Info.plist"
test -x "$app/Nagi"
grep -m 1 -E 'libaria2\.a.*aria2api' build/Nagi-LinkMap.txt
grep -F 'nagi_core_version' build/Nagi-LinkMap.txt
LC_ALL=C grep -aqF '1.37.0-motrix.30' "$app/Nagi"
mkdir "$work/Payload"
ditto --norsrc "$app" "$work/Payload/Nagi.app"
ipa=Nagi-0.6.0-unsigned.ipa
if [[ "${NAGI_ENABLE_LIVE_ACTIVITY:-1}" == 0 ]]; then ipa=Nagi-0.6.0-lite-unsigned.ipa; fi
grep -m 1 -F '_nagi_inspect' build/Nagi-LinkMap.txt
grep -m 1 -F '_nagi_stream' build/Nagi-LinkMap.txt
grep -m 1 -F '_nagi_http' build/Nagi-LinkMap.txt
(cd "$work" && /usr/bin/zip -qry "$ipa" Payload)
python3 Scripts/verify-ipa.py "$work/$ipa"
mv "$work/$ipa" "$root/$ipa"
(cd "$root" && shasum -a 256 "$ipa" | tee "$ipa.sha256")
