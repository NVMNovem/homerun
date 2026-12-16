#!/bin/bash
# Installs (or updates) the latest release of Homerun on this Mac:
#   ~/Applications/Homerun.app and a `homerun` command in ~/.local/bin.
#
#   curl -fsSL https://homerun.novem.international/install | bash
#
# Every main build is released by CI and ad-hoc signed, not notarized: Developer ID signing and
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
# The newest release (every main build is one: 0.0.1, 0.0.2, …). Not /releases/latest: GitHub
# leaves pre-releases out of that, and everything before 1.0.0 is one.
tag="$(curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=1" \
    | grep -o '"tag_name": *"[^"]*"' | head -1 | sed 's/.*"\([^"]*\)"$/\1/')" \
    || fail "could not ask GitHub for the newest release."
[ -n "$tag" ] || fail "$REPO has no release yet."
url="https://github.com/$REPO/releases/download/$tag/Homerun.zip"
echo "Downloading Homerun ${tag}…"
curl -fL --retry 3 --progress-bar -o "$tmp/Homerun.zip" "$url" \
    || fail "could not download $url."

mkdir -p "$APP_DIR" "$BIN_DIR"
# A running Homerun window keeps running the old version after its files are replaced, and
# `open` below would only bring that old process forward. Quit it first (the agent keeps serving).
if pgrep -x HomerunApp >/dev/null 2>&1; then
    echo "Quitting the open Homerun app…"
    osascript -e 'tell application id "com.novem.homerun" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x HomerunApp >/dev/null 2>&1 || break; sleep 0.5; done
    pkill -x HomerunApp 2>/dev/null || true
fi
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

# An update: register the agent again from the new app, so launchd runs the new version from
# here and not from whichever copy registered it first (an older build from source, say).
# Running jobs are stopped.
if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
    echo "Restarting the Homerun agent from the new app…"
    "$APP_DIR/Homerun.app/Contents/MacOS/homerun" agent reset \
        || echo "The agent did not restart; open Homerun, it shows what to do."
fi

version="$(defaults read "$APP_DIR/Homerun.app/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo "?")"
build="$(defaults read "$APP_DIR/Homerun.app/Contents/Info" CFBundleVersion 2>/dev/null || echo "?")"
echo "Installed Homerun $version (build $build) in $APP_DIR."
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo "Add $BIN_DIR to your PATH:  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc && source ~/.zshrc" ;;
esac
echo "Opening Homerun: it walks you through the rest. (Headless Mac? homerun sign-in, then homerun setup.)"
open "$APP_DIR/Homerun.app" || true
