#!/bin/bash
# Release build of the macOS app for other Macs: Developer ID signed,
# hardened runtime, notarized by Apple, in a stapled .dmg.
#
#   tool/macos_release.sh            # build, sign, notarize, staple
#   tool/macos_release.sh --no-notarize
#
# Signing is Xcode's cloud-managed Developer ID (team in the Runner
# target), so no certificate needs to be in the keychain. Notarizing needs
# a notarytool profile named "printvoyant" in the login keychain, made once:
#
#   xcrun notarytool store-credentials printvoyant \
#     --apple-id <apple id> --team-id XZA9DBD2F7
#
# (it asks for an app-specific password from account.apple.com).
# Output: build/macos/dist/Printvoyant-<version>.dmg
set -euo pipefail

cd "$(dirname "$0")/.."
PROFILE=printvoyant
DIST=build/macos/dist
notarize=1
[[ "${1:-}" == "--no-notarize" ]] && notarize=0

version=$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)
build=$(sed -n 's/^version: *[^+]*+\(.*\)/\1/p' pubspec.yaml)
dmg="$DIST/Printvoyant-$version.dmg"

if (( notarize )) && ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  echo "No notarytool profile '$PROFILE': see the top of $0, or pass --no-notarize." >&2
  exit 1
fi

rm -rf "$DIST"
mkdir -p "$DIST"

echo "== flutter build macos --release ($version+$build)"
flutter build macos --release

echo "== archive"
xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -archivePath "$DIST/Printvoyant.xcarchive" -allowProvisioningUpdates -quiet archive

echo "== export (Developer ID)"
xcodebuild -exportArchive -archivePath "$DIST/Printvoyant.xcarchive" \
  -exportOptionsPlist macos/ExportOptions.plist -exportPath "$DIST/export" \
  -allowProvisioningUpdates -quiet
app="$DIST/export/Printvoyant.app"
codesign --verify --deep --strict "$app"
sig=$(codesign -dvv "$app" 2>&1)
[[ "$sig" == *'(runtime)'* ]] || { echo "No hardened runtime" >&2; exit 1; }

echo "== dmg"
stage="$DIST/dmg"
mkdir -p "$stage"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Printvoyant $version" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg" >/dev/null
rm -rf "$stage"

if (( notarize )); then
  echo "== notarize (a few minutes)"
  xcrun notarytool submit "$dmg" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$dmg"
  # The DMG is unsigned (the cloud certificate can't sign one), so ask
  # Gatekeeper about the app inside it, as a downloaded copy would be.
  mnt=$(hdiutil attach -nobrowse -readonly "$dmg" | tail -1 | cut -f3)
  spctl -a -t exec -vv "$mnt/Printvoyant.app"
  hdiutil detach "$mnt" >/dev/null
fi

echo "== done: $dmg"
