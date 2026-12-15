#!/bin/bash
# Builds Homerun.app: the app (HomerunApp, window and menu bar), the CLI, the agent and the VM
# helper in Contents/MacOS, the launch agent plist in Contents/Library/LaunchAgents, hardened runtime, and
# the virtualization entitlement on homerun-vm only (spike S7).
#
#   Scripts/make-bundle.sh                      # ad-hoc signed, for this Mac
#   HOMERUN_SIGN="Apple Development: …" Scripts/make-bundle.sh
#
# With an Apple Development identity the agent checks that XPC callers carry the same Team ID.
# Developer ID signing and notarization come with the release milestone.
set -euo pipefail
cd "$(dirname "$0")/.."
IDENTITY="${HOMERUN_SIGN:--}"
OUT="${HOMERUN_OUT:-.build/Homerun.app}"
VERSION="$(git describe --tags --always 2>/dev/null || echo 0.0.0)"

swift build -c release --product homerun
swift build -c release --product homerund
swift build -c release --product homerun-vm
swift build -c release --product HomerunApp
BIN="$(swift build -c release --show-bin-path)"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Library/LaunchAgents"
cp "$BIN/HomerunApp" "$BIN/homerun" "$BIN/homerund" "$BIN/homerun-vm" "$OUT/Contents/MacOS/"
cp Resources/LaunchAgents/com.novem.homerun.agent.plist "$OUT/Contents/Library/LaunchAgents/"
cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>com.novem.homerun</string>
	<key>CFBundleName</key><string>Homerun</string>
	<key>CFBundleExecutable</key><string>HomerunApp</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>${VERSION}</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>26.0</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
	<!-- Menu bar app; the Dock icon shows only while the window is open. -->
	<key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

sign() { codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$@"; }
sign --entitlements Resources/Entitlements/homerun-vm.entitlements "$OUT/Contents/MacOS/homerun-vm"
sign "$OUT/Contents/MacOS/homerund"
sign "$OUT/Contents/MacOS/homerun"
sign "$OUT/Contents/MacOS/HomerunApp"
sign "$OUT"
codesign --verify --deep --strict "$OUT"
echo "Built $OUT (signed: $IDENTITY)"
echo "Open the app: open $OUT  (or the CLI from inside the bundle: $OUT/Contents/MacOS/homerun doctor)"
