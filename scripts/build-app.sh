#!/bin/sh
# Builds build/rc-tray.app. Without SIGN_IDENTITY the signature is ad hoc: good for this Mac only.
# VERSION overrides the version from Info.plist.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --arch arm64
app=build/rc-tray.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/RcTray "$app/Contents/MacOS/RcTray"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
if [ -n "${VERSION:-}" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
fi
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"
else
    codesign --force --sign - "$app"
fi
echo "$app"
