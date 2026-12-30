#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
gen=build/tools/xcodegen/bin/xcodegen
[[ -x "$gen" ]] || bash Scripts/install-xcodegen.sh
"$gen" generate
python3 Scripts/http_fixture.py --check
python3 Scripts/http_fixture.py &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
sleep 1
kill -0 "$server"
device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
devices=json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    if "iOS-" in runtime and int(runtime.split("iOS-")[1].split("-")[0]) >= 26:
        for d in devices[runtime]:
            if d["name"].startswith("iPhone"):
                print(d["udid"])
                sys.exit()
sys.exit("Install iOS 26+ Simulator")
')
printf '%s\n' "$device" > build/test-device
xcrun simctl bootstatus "$device" -b
xcodebuild -project Nagi.xcodeproj -scheme Nagi -configuration Debug \
 -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$PWD/build/simulator" \
 -parallel-testing-enabled NO -only-testing:NagiTests test
