#!/bin/bash
# Builds Homerun.app: the app (HomerunApp, window and menu bar), the CLI, the agent, the VM
# helper and the macOS guest agent in Contents/MacOS, the app icon (Resources/AppIcon/Homerun.icon, made in Icon Composer) in
# Contents/Resources, the launch agent plist in Contents/Library/LaunchAgents, hardened runtime, and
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
# CI passes the release version (0.0.1, 0.0.2, …; Scripts/next-version.sh); a local build says which commit it is.
VERSION="${HOMERUN_VERSION:-$(cat VERSION)-dev+$(git rev-parse --short HEAD 2>/dev/null || echo unknown)}"
# CI passes its run number, so every release has a build number people can compare.
BUILD="${HOMERUN_BUILD:-0}"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
BUILT_AT="$(date -u '+%Y-%m-%d %H:%M UTC')"
# release for anything people install; CI's pull requests use debug, which the tests already built.
CONFIGURATION="${HOMERUN_CONFIGURATION:-release}"

swift build -c "$CONFIGURATION"
BIN="$(swift build -c "$CONFIGURATION" --show-bin-path)"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Library/LaunchAgents" "$OUT/Contents/Resources"
cp "$BIN/HomerunApp" "$BIN/homerun" "$BIN/homerund" "$BIN/homerun-vm" "$BIN/homerun-guest" "$OUT/Contents/MacOS/"
cp Resources/LaunchAgents/com.novem.homerun.agent.plist "$OUT/Contents/Library/LaunchAgents/"
# The Icon Composer icon compiles to Assets.car (light, dark and tinted layers) plus Homerun.icns for
# places that still read a flat icon. There is no Xcode project, so actool runs here. Colors.xcassets
# holds the accent colour (Homerun teal), which the sidebar and system controls use.
xcrun actool Resources/AppIcon/Homerun.icon Resources/Colors.xcassets --compile "$OUT/Contents/Resources" \
	--app-icon Homerun --accent-color AccentColor --include-all-app-icons --platform macosx --target-device mac \
	--minimum-deployment-target 26.0 --output-partial-info-plist "$(mktemp -t homerun-icon)" \
	--output-format human-readable-text --errors --warnings
cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>com.novem.homerun</string>
	<key>CFBundleName</key><string>Homerun</string>
	<key>CFBundleExecutable</key><string>HomerunApp</string>
	<key>CFBundleIconName</key><string>Homerun</string>
	<key>CFBundleIconFile</key><string>Homerun</string>
	<key>NSAccentColorName</key><string>AccentColor</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>${VERSION}</string>
	<key>CFBundleVersion</key><string>${BUILD}</string>
	<key>HomerunCommit</key><string>${COMMIT}</string>
	<key>HomerunBuiltAt</key><string>${BUILT_AT}</string>
	<key>LSMinimumSystemVersion</key><string>26.0</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
	<!-- Menu bar app; the Dock icon shows only while the window is open. -->
	<key>LSUIElement</key><true/>
	<key>NSLocalNetworkUsageDescription</key><string>Homerun sets up a new macOS virtual machine on this Mac over its private network while it builds a macOS environment.</string>
</dict>
</plist>
PLIST

sign() { codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$@"; }
sign --entitlements Resources/Entitlements/homerun-vm.entitlements "$OUT/Contents/MacOS/homerun-vm"
sign "$OUT/Contents/MacOS/homerun-guest"
sign "$OUT/Contents/MacOS/homerund"
sign "$OUT/Contents/MacOS/homerun"
sign "$OUT/Contents/MacOS/HomerunApp"
sign "$OUT"
codesign --verify --deep --strict "$OUT"
echo "Built $OUT (signed: $IDENTITY)"
echo "Open the app: open $OUT  (or the CLI from inside the bundle: $OUT/Contents/MacOS/homerun doctor)"
