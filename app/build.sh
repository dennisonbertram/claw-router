#!/bin/bash
# Builds "Claw Router.app" into app/build.
#   ./build.sh             for this Mac's own use
#   ./build.sh --release   signed for others, notarized by Apple, in a disk image
# A release needs a Developer ID certificate, and once:
#   xcrun notarytool store-credentials claw-router
# SIGN_AS=- tries out a release without a certificate, and without Apple.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(cat VERSION)"; APP="build/Claw Router.app"; DMG="build/Claw-Router.dmg"
RELEASE=0; [[ "${1:-}" != --release ]] || RELEASE=1

ARCHS=(); (( ! RELEASE )) || ARCHS=(--arch arm64 --arch x86_64)
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/ClawRouter"

rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/claw-router"
cp "$BIN" "$APP/Contents/MacOS/ClawRouter"; strip -S "$APP/Contents/MacOS/ClawRouter"
cp AppIcon.icns "$APP/Contents/Resources/"
cp -R ../cr ../lib ../chief ../providers ../menubar ../LICENSE "$APP/Contents/Resources/claw-router/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.dennisonbertram.claw-router</string>
  <key>CFBundleName</key><string>Claw Router</string>
  <key>CFBundleExecutable</key><string>ClawRouter</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$(git rev-list --count HEAD)</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

if (( ! RELEASE )); then codesign --force --sign - "$APP"; echo "Built $PWD/$APP"; exit; fi

SIGN_AS="${SIGN_AS:-Developer ID Application}"; TIME=--timestamp; [[ "$SIGN_AS" != - ]] || TIME=--timestamp=none
codesign --force --options runtime $TIME --sign "$SIGN_AS" "$APP"
codesign --verify --strict "$APP"
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"; hdiutil create -quiet -volname "Claw Router" -srcfolder "$STAGE" -format UDZO "$DMG"
codesign $TIME --sign "$SIGN_AS" "$DMG"
[[ "$SIGN_AS" != - ]] || { echo "Built $PWD/$DMG, not for others"; exit; }
xcrun notarytool submit "$DMG" --keychain-profile "${NOTARY_PROFILE:-claw-router}" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
echo "Ready: $PWD/$DMG"
