#!/bin/sh
# Builds the iOS FTPS client (ios/Runner/FtpsSession.swift) for the Mac with
# the OpenSSL pod's macOS slice, and runs the probe. Needs `pod install` in
# ios/ first. Arguments go to main.swift.
set -e
root=$(cd "$(dirname "$0")/../.." && pwd)
fw="$root/ios/Pods/OpenSSL-Universal/OpenSSL.xcframework/macos-arm64_x86_64"
out="${TMPDIR:-/tmp}/printvoyant_ios_ftps_probe"
swiftc -O -F "$fw" -framework OpenSSL -Xlinker -rpath -Xlinker "$fw" \
  "$root/ios/Runner/FtpsSession.swift" "$root/tool/ios_ftps_probe/main.swift" -o "$out"
exec "$out" "$@"
