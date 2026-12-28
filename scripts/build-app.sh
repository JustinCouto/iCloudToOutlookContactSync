#!/bin/bash
# Builds dist/iCloudToOutlookContactSync.app (Intel + Apple silicon) and dist/iCloudToOutlookContactSync.zip.
# Needs Xcode (a universal build does not work with the command line tools alone).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/iCloudToOutlookContactSync"

APP="dist/iCloudToOutlookContactSync.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/iCloudToOutlookContactSync"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The setup window shows the same artwork as the web page.
cp docs/brand.svg "$APP/Contents/Resources/brand.svg"

# Ad-hoc signature: no Apple Developer account needed.
codesign --force --sign - "$APP"

ditto -c -k --keepParent "$APP" dist/iCloudToOutlookContactSync.zip
echo "Built $APP and dist/iCloudToOutlookContactSync.zip"
