#!/bin/sh
# Builds, signs, notarizes and packages build/rc-tray-<version>.dmg.
#
#   SIGN_IDENTITY="Developer ID Application: ..." NOTARY_PROFILE=rc-tray scripts/release.sh 1.0.0
#
# The profile is created once with `xcrun notarytool store-credentials rc-tray`.
set -eu
cd "$(dirname "$0")/.."
VERSION="${1:?usage: release.sh <version>}"
export VERSION
: "${SIGN_IDENTITY:?set it to a Developer ID Application certificate}"
: "${NOTARY_PROFILE:?set it to a notarytool keychain profile}"

notarize() {
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

scripts/build-app.sh
app=build/rc-tray.app
dmg="build/rc-tray-$VERSION.dmg"

# The app gets its own ticket, so it opens offline after being copied out of the image.
ditto -c -k --keepParent "$app" build/notarize.zip
notarize build/notarize.zip
rm build/notarize.zip
xcrun stapler staple "$app"

rm -rf build/dmg "$dmg"
mkdir build/dmg
ditto "$app" build/dmg/rc-tray.app
ln -s /Applications build/dmg/Applications
hdiutil create -volname "rc-tray $VERSION" -srcfolder build/dmg -ov -format UDZO "$dmg"
rm -rf build/dmg
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"

xcrun stapler validate "$app"
xcrun stapler validate "$dmg"
spctl --assess --type execute --verbose=2 "$app"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
shasum -a 256 "$dmg"
