#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
client_dir="${script_dir:h}"

local_xcodegen="$client_dir/.tools/xcodegen"
if [[ -x "$local_xcodegen" ]]; then
  xcodegen_command="$local_xcodegen"
elif command -v xcodegen >/dev/null 2>&1; then
  xcodegen_command="$(command -v xcodegen)"
else
  print "XcodeGen is required to generate the Xcode project."
  print "Run the project setup step again to install its local copy."
  exit 1
fi

cd "$client_dir"
"$xcodegen_command" generate --spec project.yml
open TimeCollectionMobile.xcodeproj
