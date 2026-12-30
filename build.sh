#!/bin/zsh
# Builds "Friendly Keyboard.app" in ./build. release.sh sets APP, ARCH and SIGN.
VERSION=0.1
set -e
cd "${0:A:h}"
APP="${APP:-build/Friendly Keyboard.app}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Model/predict.py LICENSE CREDITS.md "$APP/Contents/Resources/"
# Built beside the old one and swapped in, so a keyboard that is running is not disturbed.
swiftc -target "${ARCH:-$(uname -m)}-apple-macos14.0" -O -swift-version 5 -o "$APP/Contents/MacOS/.new" Sources/*.swift
mv -f "$APP/Contents/MacOS/.new" "$APP/Contents/MacOS/FriendlyKeyboard"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.friendly-keyboard</string>
<key>CFBundleName</key><string>Friendly Keyboard</string>
<key>CFBundleExecutable</key><string>FriendlyKeyboard</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# A stable signature keeps the Accessibility permission valid after rebuilding.
ID=${SIGN:-$(security find-identity -v -p codesigning | awk '/[0-9]+\)/{print $2; exit}')}
codesign --force --sign "${ID:--}" "$APP"
echo "Built $APP"
