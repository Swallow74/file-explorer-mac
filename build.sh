#!/bin/bash
# Builds File Explorer.app from source. Needs the Swift 6 toolchain from Xcode
# (the Command Line Tools lack the SwiftUI macro plugin).
set -e
cd "$(dirname "$0")"

command -v swiftc >/dev/null 2>&1 || {
    echo "swiftc not found. Install Xcode, or point xcode-select at one:"
    echo "    sudo xcode-select -s /Applications/Xcode.app"
    exit 1
}

APP="build/File Explorer.app"
NAME="File Explorer"
BUNDLE_ID="com.winexplorer.mac"
# The release script stamps the real version through FE_VERSION.
VERSION="${FE_VERSION:-1.0}"

# Apple Silicon only (arm64), macOS 14+.
echo "==> Compiling"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

compile() {  # <target-triple> <output>
    swiftc -O -whole-module-optimization -target "$1" Sources/*.swift -o "$2"
}

compile arm64-apple-macos14.0 "$APP/Contents/MacOS/FileExplorer"

echo "==> Building icon"
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swiftc -O Tools/MakeIcon.swift -o build/makeicon
# Each size is drawn at its own resolution rather than downscaled, so the small
# variants can use the simplified artwork.
for spec in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" "128 128x128" \
            "256 128x128@2x" "256 256x256" "512 256x256@2x" "512 512x512" "1024 512x512@2x"; do
    set -- $spec
    build/makeicon "$ICONSET/icon_$2.png" "$1" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
build/makeicon "$APP/Contents/Resources/AppIcon.png" 1024 >/dev/null
rm -f build/makeicon

echo "==> Copying translations"
# One <code>.lproj/Localizable.strings per language; English is the built-in text.
LOCALIZATIONS="<string>en</string>"
for dir in Resources/*.lproj; do
    [ -d "$dir" ] || continue
    cp -R "$dir" "$APP/Contents/Resources/"
    LOCALIZATIONS="$LOCALIZATIONS<string>$(basename "$dir" .lproj)</string>"
done

echo "==> Bundling archive helpers"
# unar/lsar (LGPL) read RAR, multi-volume sets and lone .gz/.bz2/.xz files.
# Separate executables on purpose: see Vendor/unar and Tools/build-unar.sh.
mkdir -p "$APP/Contents/Helpers"
cp Vendor/unar/unar Vendor/unar/lsar "$APP/Contents/Helpers/"
cp Vendor/unar/LICENSE "$APP/Contents/Resources/unar-LICENSE.txt"

echo "==> Writing Info.plist"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key> <string>en</string>
    <key>CFBundleLocalizations</key>     <array>$LOCALIZATIONS</array>
    <key>CFBundleName</key>              <string>$NAME</string>
    <key>CFBundleDisplayName</key>       <string>$NAME</string>
    <key>CFBundleExecutable</key>        <string>FileExplorer</string>
    <key>CFBundleIdentifier</key>        <string>$BUNDLE_ID</string>
    <key>CFBundleIconFile</key>          <string>AppIcon</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key>           <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>    <string>14.0</string>
    <key>FEUpdateRepo</key>              <string>${FE_UPDATE_REPO:-Swallow74/file-explorer-mac}</string>
    <key>NSHighResolutionCapable</key>   <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>      <string>Folder</string>
            <key>CFBundleTypeRole</key>      <string>Viewer</string>
            <key>LSHandlerRank</key>         <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array><string>public.folder</string><string>public.volume</string></array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>      <string>File</string>
            <key>CFBundleTypeRole</key>      <string>None</string>
            <key>LSHandlerRank</key>         <string>None</string>
            <key>LSItemContentTypes</key>
            <array><string>public.item</string></array>
        </dict>
    </array>
    <key>NSQuitAlwaysKeepsWindows</key>  <false/>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>File Explorer needs access to show the contents of your Desktop.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>File Explorer needs access to show the contents of your Documents folder.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>File Explorer needs access to show the contents of your Downloads folder.</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>File Explorer needs access to show the contents of connected drives.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>File Explorer looks for computers and shared folders on your network.</string>
    <key>NSBonjourServices</key>
    <array><string>_smb._tcp</string><string>_afpovertcp._tcp</string></array>
    <key>NSPhotoLibraryUsageDescription</key>
    <string>File Explorer needs access to show photos in the Gallery.</string>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>  <string>com.winexplorer.mac.quick-access</string>
            <key>UTTypeDescription</key> <string>File Explorer Quick access entry</string>
            <key>UTTypeConformsTo</key>   <array><string>public.data</string></array>
            <key>UTTypeTagSpecification</key> <dict/>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>  <string>com.winexplorer.mac.file-selection</string>
            <key>UTTypeDescription</key> <string>File Explorer dragged selection</string>
            <key>UTTypeConformsTo</key>   <array><string>public.data</string></array>
            <key>UTTypeTagSpecification</key> <dict/>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> Signing"
# Nested helpers are signed one by one, then the app seals them; --deep is not needed.
codesign --force --sign - "$APP"/Contents/Helpers/* 2>/dev/null || true
codesign --force --sign - "$APP" 2>/dev/null || echo "   (ad-hoc signing skipped)"

echo "==> Done: $APP"
