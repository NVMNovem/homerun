#!/bin/bash
# Installs (or updates) the latest preview of Homerun on this Mac:
#   ~/Applications/Homerun.app and a `homerun` command in ~/.local/bin.
#
#   curl -fsSL https://homerun.novem.international/install | bash
#
# The preview is built by CI from main and ad-hoc signed, not notarized: Developer ID signing and
# notarization come with the release.
set -euo pipefail

REPO="NVMNovem/homerun"
APP_DIR="$HOME/Applications"
BIN_DIR="$HOME/.local/bin"
LABEL="com.novem.homerun.agent"

fail() { echo "homerun install: $*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "Homerun runs on macOS only."
[ "$(uname -m)" = arm64 ] || fail "Homerun needs an Apple silicon Mac."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 26 ] || fail "Homerun needs macOS 26 or later (this Mac has $(sw_vers -productVersion))."

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "Downloading the latest Homerun preview…"
curl -fL --retry 3 --progress-bar -o "$tmp/Homerun.zip" \
    "https://github.com/$REPO/releases/download/preview/Homerun.zip" \
    || fail "could not download the preview from github.com/$REPO/releases."

mkdir -p "$APP_DIR" "$BIN_DIR"
rm -rf "$APP_DIR/Homerun.app"
ditto -x -k "$tmp/Homerun.zip" "$APP_DIR"
xattr -dr com.apple.quarantine "$APP_DIR/Homerun.app" 2>/dev/null || true
codesign --verify --deep --strict "$APP_DIR/Homerun.app" || fail "the downloaded app does not verify."

# A wrapper, not a symlink: the CLI must run from inside the bundle so launchd finds the agent.
cat > "$BIN_DIR/homerun" <<EOF
#!/bin/sh
exec "$APP_DIR/Homerun.app/Contents/MacOS/homerun" "\$@"
EOF
chmod 755 "$BIN_DIR/homerun"

# An update: restart a running agent so it runs the new version. Running jobs are stopped.
if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
    echo "Restarting the Homerun agent…"
    launchctl kickstart -k "gui/$(id -u)/$LABEL" || true
fi

version="$(defaults read "$APP_DIR/Homerun.app/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo "?")"
echo "Installed Homerun $version in $APP_DIR."
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo "Add $BIN_DIR to your PATH:  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc && source ~/.zshrc" ;;
esac
echo "Opening Homerun: it walks you through the rest. (Headless Mac? homerun sign-in, then homerun setup.)"
open "$APP_DIR/Homerun.app" || true
