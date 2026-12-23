#!/bin/bash
# Signed, notarized and stapled DMG for manual installs: dmg.sh <stapled app> <dmg>
# The in-app updater never uses it: it downloads the zip.
set -e
APP="${1:?usage: dmg.sh <app> <dmg>}"; DMG="${2:?usage: dmg.sh <app> <dmg>}"
IDENTITY=$(security find-identity -v -p codesigning \
    | grep "Developer ID Application" | head -1 | sed 's/.*"\(.*\)"/\1/')
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
xcrun stapler validate "$APP"
ditto "$APP" "$STAGE/$(basename "$APP")"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "File Explorer" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "${NOTARY_PROFILE:-dev-notary}" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
