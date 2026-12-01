#!/usr/bin/env bash
# Builds SensorBar.app (universal: arm64 + x86_64), signs it ad hoc and packages
# a zip and a dmg into dist/.
#
#   ./scripts/build-app.sh                 # version from the VERSION file
#   VERSION=0.2.0 ./scripts/build-app.sh
#   ARCHS=arm64 ./scripts/build-app.sh     # faster, Apple silicon only
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="SensorBar"
VERSION="${VERSION:-$(tr -d '[:space:]' < VERSION)}"
BUILD_NUMBER="${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}"
ARCHS="${ARCHS:-arm64 x86_64}"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

echo "==> Building $APP_NAME $VERSION (build $BUILD_NUMBER) for: $ARCHS"
rm -rf "$DIST"
mkdir -p "$DIST"

binaries=()
for arch in $ARCHS; do
  swift build -c release --arch "$arch" --product "$APP_NAME"
  bin_dir="$(swift build -c release --arch "$arch" --show-bin-path)"
  binaries+=("$bin_dir/$APP_NAME")
done

echo "==> Assembling $APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${binaries[@]}" -output "$APP/Contents/MacOS/$APP_NAME"
lipo -info "$APP/Contents/MacOS/$APP_NAME"

sed -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD__/$BUILD_NUMBER/g" \
  "$ROOT/Support/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Generating the app icon"
ICONSET="$DIST/AppIcon.iconset"
if swift "$ROOT/scripts/make-icon.swift" "$ICONSET" \
  && iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; then
  echo "icon ok"
else
  echo "warning: icon generation failed, continuing without a custom icon" >&2
fi
rm -rf "$ICONSET"

echo "==> Signing (ad hoc)"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "==> Packaging"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/$APP_NAME-$VERSION.zip"

DMG_ROOT="$DIST/dmg-root"
mkdir -p "$DMG_ROOT"
cp -R "$APP" "$DMG_ROOT/"
ln -s /Applications "$DMG_ROOT/Applications"
for attempt in 1 2 3; do
  if hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DIST/$APP_NAME-$VERSION.dmg"; then
    break
  fi
  if [ "$attempt" = 3 ]; then
    echo "error: hdiutil failed three times" >&2
    exit 1
  fi
  echo "hdiutil failed, retrying in 5 s…" >&2
  sleep 5
done
rm -rf "$DMG_ROOT"

(cd "$DIST" && shasum -a 256 "$APP_NAME-$VERSION.zip" "$APP_NAME-$VERSION.dmg" > SHA256SUMS.txt)

echo "==> Done"
ls -lh "$DIST"
cat "$DIST/SHA256SUMS.txt"
