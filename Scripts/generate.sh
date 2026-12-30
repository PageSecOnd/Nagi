#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
spec=project.yml
if [[ "${NAGI_ENABLE_LIVE_ACTIVITY:-1}" == 0 ]]; then
  spec=build/lite.yml
  ruby -ryaml -e '
    y=YAML.load_file("project.yml")
    y["targets"].delete("NagiLive")
    a=y["targets"]["Nagi"]
    a.delete("dependencies")
    a["settings"]["base"].delete("SWIFT_ACTIVE_COMPILATION_CONDITIONS")
    puts YAML.dump(y)' > "$spec"
  cp "$spec" .nagi-lite.yml
  spec=.nagi-lite.yml
  trap 'rm -f .nagi-lite.yml' EXIT
fi
build/tools/xcodegen/bin/xcodegen generate --spec "$spec"
