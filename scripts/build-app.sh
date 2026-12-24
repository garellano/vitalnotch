#!/bin/bash
# Builds dist/VitalNotch.app from the Swift package, for this Mac.
# scripts/release.sh sets ARCHS and SIGN_IDENTITY to make the one that others download.
set -euo pipefail
cd "$(dirname "$0")/.."

build=(swift build -c release)
for arch in ${ARCHS:-}; do build+=(--arch "$arch"); done
"${build[@]}" --quiet
bin=$("${build[@]}" --show-bin-path)
app=dist/VitalNotch.app
version=0.1.0

rm -rf dist/VitalNotch.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
cp "$bin/VitalNotch" "$app/Contents/MacOS/"
cp "$bin/vitalnotch-hook" "$app/Contents/Helpers/"
# The debug symbols name the folders of whoever built it, and nobody else has the files they point to.
strip -Sx "$app/Contents/MacOS/VitalNotch" "$app/Contents/Helpers/vitalnotch-hook"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.garellano.vitalnotch</string>
  <key>CFBundleName</key><string>VitalNotch</string>
  <key>CFBundleExecutable</key><string>VitalNotch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>VitalNotch uses this to bring the terminal tab of a Claude session to the front.</string>
</dict></plist>
PLIST
# The hardened runtime keeps other programs from loading code into the app and borrowing its
# permission to control the terminal. Asking for that permission then needs an entitlement.
sign=(codesign --force --options runtime --sign "${SIGN_IDENTITY:--}")
[ -z "${SIGN_IDENTITY:-}" ] || sign+=(--timestamp)
"${sign[@]}" "$app/Contents/Helpers/vitalnotch-hook"
"${sign[@]}" --entitlements scripts/VitalNotch.entitlements "$app"
echo "Built $app"
