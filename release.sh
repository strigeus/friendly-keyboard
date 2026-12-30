#!/bin/zsh
# Makes the download for Apple silicon in build/release. Uploads nothing.
# It is signed without a certificate, because a certificate can show the developer's name.
set -e
cd "${0:A:h}"
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first, so that the download matches the published code."; exit 1; }
OUT=build/release; APP="$OUT/Friendly Keyboard.app"
mkdir -p "$OUT"
APP="$APP" ARCH=arm64 SIGN=- ./build.sh
V=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
ZIP="$OUT/Friendly-Keyboard-$V-arm64.zip"
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"

# Look at what is really in the file, unpacked again
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ditto -x -k "$ZIP" "$T/app"; A="$T/app/Friendly Keyboard.app"
{ whoami; git config --global user.name; git config --global user.email; [[ -f .private-words ]] && cat .private-words; echo "/U""sers/"; } | awk 'length > 2' > "$T/words"
if LC_ALL=C grep -rqiaF -f "$T/words" "$T/app" "$ZIP"; then echo "✗ private information in the download"; rm -f "$ZIP"; exit 1; fi
codesign --verify --deep --strict "$A"
codesign -dvv "$A" 2> "$T/sign"
if ! grep -q "Signature=adhoc" "$T/sign" || grep -q "^Authority" "$T/sign"; then echo "✗ the signature may show a name"; rm -f "$ZIP"; exit 1; fi
[[ $(lipo -archs "$A/Contents/MacOS/FriendlyKeyboard") == arm64 ]]
"$A/Contents/MacOS/FriendlyKeyboard" --selftest > "$T/test" 2>&1 && ! grep -q "^FAIL" "$T/test" || { echo "✗ the tests fail"; grep FAIL "$T/test"; exit 1; }
echo "✓ version $V, no private information, tests pass"
find "$T/app" -type f | sed "s|$T/app/||"
shasum -a 256 "$ZIP"
