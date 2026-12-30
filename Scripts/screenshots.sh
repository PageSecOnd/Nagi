#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/simulator/Build/Products/Debug-iphonesimulator/Nagi.app"
test -x "$app/Nagi"
mkdir -p build/screenshots
phone=$(cat build/test-device)
pad=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if not any(d["udid"] == sys.argv[1] for d in devices):
        continue
    for device in devices:
        if device["name"].startswith("iPad"):
            print(device["udid"])
            sys.exit()
sys.exit("No iPad for the tested runtime")
' "$phone")

capture() {
  local id="$1" name="$2"
  xcrun simctl bootstatus "$id" -b
  xcrun simctl install "$id" "$app"
  xcrun simctl launch --terminate-running-process "$id" com.nonishiki.nagi \
    -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
  sleep 12
  xcrun simctl io "$id" screenshot "build/screenshots/$name.png"
  xcrun simctl terminate "$id" com.nonishiki.nagi
  xcrun simctl shutdown "$id"
}
capture "$phone" iPhone
capture "$pad" iPad
