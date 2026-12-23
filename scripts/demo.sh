#!/bin/bash
# Builds the app and opens the demo in an iPhone simulator. No API keys, no signing, no account.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodebuild >/dev/null || { echo "Install Xcode 16 or later from the App Store first."; exit 1; }
command -v xcodegen >/dev/null || { echo "XcodeGen is needed: brew install xcodegen"; exit 1; }

# A booted iPhone if there is one, otherwise the first available.
DEVICE=$(xcrun simctl list devices available | grep -E '^ +iPhone' | grep Booted | head -1 | grep -oE '[0-9A-F-]{36}' || true)
[ -n "$DEVICE" ] || DEVICE=$(xcrun simctl list devices available | grep -E '^ +iPhone' | head -1 | grep -oE '[0-9A-F-]{36}' || true)
[ -n "$DEVICE" ] || { echo "No iPhone simulator found. Add one in Xcode > Settings > Components."; exit 1; }

xcodegen generate --quiet
echo "Building (the first time takes a minute or two)..."
xcodebuild -project Tribunal.xcodeproj -scheme Tribunal -destination "id=$DEVICE" -derivedDataPath build/demo build -quiet

APP=build/demo/Build/Products/Debug-iphonesimulator/Tribunal.app
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
xcrun simctl boot "$DEVICE" 2>/dev/null || true
# Xcode 27 shows simulators in DeviceHub; earlier versions use Simulator.
open -a Simulator 2>/dev/null || open "$(xcode-select -p)/../Applications/DeviceHub.app" 2>/dev/null || echo "Open the simulator window from Xcode to see it."
xcrun simctl bootstatus "$DEVICE" >/dev/null
xcrun simctl install "$DEVICE" "$APP"
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl launch "$DEVICE" "$BUNDLE_ID" -demo >/dev/null
echo "Demo is running. Tap TOAST, then Run the Tribunal."
