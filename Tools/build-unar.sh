#!/bin/bash
# Rebuilds the bundled RAR/archive helpers (unar + lsar, XADMaster, LGPL-2.1+)
# into Vendor/unar/ with a macOS 14 deployment target. The Homebrew bottle is
# built for the newest macOS only, so it cannot be shipped as is.
#
#   ./Tools/build-unar.sh            # builds v1.10.8 (see below)
#
# Sources: https://github.com/MacPaw/XADMaster (tag v1.10.8, sha256 below)
#          https://github.com/MacPaw/universal-detector (tag 1.1)
set -e
cd "$(dirname "$0")/.."
OUT="$PWD/Vendor/unar"
XAD_VERSION=1.10.8
XAD_SHA=652953d7988b3c33f4f52b61c357afd1a7c2fc170e5e6e2219f4432b0c4cd39f
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

curl -sL "https://github.com/MacPaw/XADMaster/archive/refs/tags/v$XAD_VERSION.tar.gz" -o x.tgz
[ "$(shasum -a 256 x.tgz | cut -d' ' -f1)" = "$XAD_SHA" ] || { echo "XADMaster checksum mismatch"; exit 1; }
mkdir XADMaster UniversalDetector
tar xzf x.tgz -C XADMaster --strip-components=1
curl -sL https://github.com/MacPaw/universal-detector/archive/refs/tags/1.1.tar.gz | tar xz -C UniversalDetector --strip-components=1

FLAGS="ARCHS=arm64 ONLY_ACTIVE_ARCH=NO MACOSX_DEPLOYMENT_TARGET=14.0 CODE_SIGNING_ALLOWED=NO"
(cd UniversalDetector && xcodebuild -project UniversalDetector.xcodeproj -target libUniversalDetector.a \
    -configuration Release $FLAGS build >/dev/null)
cd XADMaster
SEARCH='$(inherited) ../UniversalDetector/build/Release'
# unar links; lsar's link step asks for libstdc++, which no longer exists, so
# it is relinked by hand against libc++.
xcodebuild -project XADMaster.xcodeproj -target unar -configuration Release $FLAGS \
    LIBRARY_SEARCH_PATHS="$SEARCH" build >/dev/null
xcodebuild -project XADMaster.xcodeproj -target lsar -configuration Release $FLAGS \
    LIBRARY_SEARCH_PATHS="$SEARCH" build >/dev/null 2>&1 || true
B="$PWD/build"
[ -x "$B/Release/lsar" ] || clang -target arm64-apple-macos14.0 -isysroot "$(xcrun --show-sdk-path)" -Os \
    -L"$B/Release" -L../UniversalDetector/build/Release \
    -filelist "$B/XADMaster.build/Release/lsar.build/Objects-normal/arm64/lsar.LinkFileList" \
    -fobjc-link-runtime -all_load -ObjC -lbz2 -framework Foundation -framework Carbon \
    -lUniversalDetector -lXADMaster -lz -lc++ -o "$B/Release/lsar"

cp "$B/Release/unar" "$B/Release/lsar" "$OUT/"
cp LICENSE "$OUT/LICENSE"
strip -x "$OUT/unar" "$OUT/lsar" 2>/dev/null || true
codesign --force --sign - "$OUT/unar" "$OUT/lsar"
echo "==> $OUT: $(ls "$OUT" | tr '\n' ' ')"
