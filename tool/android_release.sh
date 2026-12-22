#!/bin/bash
# Release APKs of the Android apps for a GitHub pre-release: phone, control
# panel and TV, signed with the release key and named as on the releases
# page.
#
#   tool/android_release.sh
#
# Raise the version in pubspec.yaml first. Needs android/key.properties
# (never committed): a build signed with the debug key can't replace an
# installed release. Publishes nothing.
# Output: build/android-dist/*.apk
set -euo pipefail

cd "$(dirname "$0")/.."
DIST=build/android-dist
OUT=build/app/outputs/flutter-apk

[[ -f android/key.properties ]] || { echo "No android/key.properties: these would be signed with the debug key." >&2; exit 1; }
sdk=${ANDROID_HOME:-$(sed -n 's/^sdk.dir=//p' android/local.properties)}
apksigner=$(ls -d "$sdk"/build-tools/*/apksigner | sort -V | tail -1)

version=$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)
build=$(sed -n 's/^version: *[^+]*+\(.*\)/\1/p' pubspec.yaml)

rm -rf "$DIST"
mkdir -p "$DIST"

# The phone app and the panel: one APK per processor, small to download.
for flavor in phone panel; do
  name=printvoyant
  [[ $flavor == panel ]] && name=printvoyant-panel
  echo "== $flavor ($version+$build)"
  flutter build apk --release --flavor "$flavor" --split-per-abi \
    --target-platform android-arm,android-arm64
  cp "$OUT/app-arm64-v8a-$flavor-release.apk" "$DIST/$name-$version-arm64.apk"
  cp "$OUT/app-armeabi-v7a-$flavor-release.apk" "$DIST/$name-$version-arm32.apk"
done

# The TV app: one APK for every TV.
echo "== tv ($version+$build)"
flutter build apk --release --flavor tv
cp "$OUT/app-tv-release.apk" "$DIST/printvoyant-tv-$version.apk"

echo "== signatures"
for apk in "$DIST"/*.apk; do
  certs=$("$apksigner" verify --print-certs "$apk")
  [[ "$certs" != *"CN=Android Debug"* ]] || { echo "$apk is signed with the debug key" >&2; exit 1; }
done

echo "== done"
ls -lh "$DIST" | awk 'NR > 1 {print $5, $9}'
