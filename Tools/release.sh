#!/bin/bash
# Signs, notarizes and staples a release build.
#
# One-time setup:
#   1. Create a "Developer ID Application" certificate:
#      Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application
#      (or download it from developer.apple.com/account/resources/certificates)
#   2. Store notarization credentials in the keychain, which prompts for an
#      app-specific password from appleid.apple.com:
#      xcrun notarytool store-credentials dev-notary \
#          --apple-id you@example.com --team-id YOURTEAMID
#
# Then:  ./Tools/release.sh 1.0.1
set -e
cd "$(dirname "$0")/.."

VERSION="${1:?usage: release.sh <version>}"
PROFILE="${NOTARY_PROFILE:-dev-notary}"
APP="build/File Explorer.app"
ZIP="build/FileExplorer-$VERSION-macOS-arm64.zip"   # what the in-app updater downloads
DMG="${ZIP%.zip}.dmg"                                 # for manual installs

IDENTITY=$(security find-identity -v -p codesigning \
    | grep "Developer ID Application" | head -1 | sed 's/.*"\(.*\)"/\1/')
if [ -z "$IDENTITY" ]; then
    echo "No Developer ID Application certificate found in the keychain."
    echo "See the setup notes at the top of this script."
    exit 1
fi
echo "==> Signing as: $IDENTITY"

FE_VERSION="$VERSION" ./build.sh

# The self-test runs before signing: a failing check must stop the release
# here, while it still costs nothing. After notarizing it would be too late.
echo "==> Self-test"
WINEXP_SELFTEST=1 "$APP/Contents/MacOS/FileExplorer"

# The helpers in Contents/Helpers are nested code: each gets the hardened
# runtime and a timestamp before the app seals them (notarization rejects
# unsigned nested executables). --deep is not needed.
for helper in "$APP"/Contents/Helpers/*; do
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$helper"
done
codesign --force --options runtime --timestamp \
    --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

./Tools/package.sh "$APP" "$ZIP"

echo "==> Notarizing (this takes a few minutes)"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait

echo "==> Stapling"
xcrun stapler staple "$APP"
./Tools/package.sh "$APP" "$ZIP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"

echo "==> DMG"
./Tools/dmg.sh "$APP" "$DMG"

echo "==> Ready: $ZIP $DMG"
echo "    gh release create v$VERSION --title \"File Explorer for Mac $VERSION\" \"$ZIP\" \"$DMG\""
