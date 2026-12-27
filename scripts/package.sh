#!/bin/bash
# Turns the built app into Saywell.ipa. It is signed without an account, only so that it says
# which abilities it needs; the tool that installs it signs it again for the device.
set -euo pipefail
app="build/Build/Products/Release-iphoneos/Saywell.app"
keyboard="$app/PlugIns/SaywellKeyboard.appex"
test -d "$keyboard"
codesign --force --sign - --entitlements Keyboard/SaywellKeyboard.entitlements "$keyboard"
codesign --force --sign - --entitlements App/Saywell.entitlements "$app"

rm -rf Payload Saywell.ipa
mkdir Payload
cp -R "$app" Payload/
zip -qry Saywell.ipa Payload
rm -rf Payload

for part in "$app" "$keyboard"; do
  echo "== $(basename "$part")"
  /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" -c "Print :CFBundleShortVersionString" \
    -c "Print :MinimumOSVersion" -c "Print :UIDeviceFamily" "$part/Info.plist"
  codesign -d --entitlements - --xml "$part" 2>/dev/null | plutil -p -
done
ls -la Saywell.ipa
