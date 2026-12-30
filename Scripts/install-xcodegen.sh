#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/tools
cd build/tools
curl -fL --retry 3 -o xcodegen.zip https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  xcodegen.zip" | shasum -a 256 -c -
ditto -x -k xcodegen.zip .
./xcodegen/bin/xcodegen --version
