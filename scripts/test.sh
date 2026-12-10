#!/bin/zsh
# Runs the test suite without Xcode (Swift Testing from the Command Line Tools).
# Usage: scripts/test.sh [--disk] [extra swift test args]
#   --disk  also runs integration tests on temporary disk images (hdiutil): APFS and exFAT.
set -euo pipefail
cd "$(dirname "$0")/.."

DEV=$(xcode-select -p)
FW="$DEV/Library/Developer/Frameworks"
LIB="$DEV/Library/Developer/usr/lib"
if [[ ! -d "$FW/Testing.framework" ]]; then
  FW="$DEV/Platforms/MacOSX.platform/Developer/Library/Frameworks"   # full Xcode layout
  LIB="$DEV/Platforms/MacOSX.platform/Developer/usr/lib"
fi

if [[ "${1:-}" == "--disk" ]]; then
  export MIRROR_DISK_TESTS=1
  shift
fi

exec swift test \
  -Xswiftc -F -Xswiftc "$FW" \
  -Xlinker -F -Xlinker "$FW" \
  -Xlinker -rpath -Xlinker "$FW" \
  -Xlinker -rpath -Xlinker "$LIB" \
  "$@"
