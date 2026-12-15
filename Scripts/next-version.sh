#!/usr/bin/env bash
# Prints the version the next main build is released as: plain semver, no "v", no suffix.
# The patch of the newest release goes up by one (0.0.1, 0.0.2, …). To start a new minor or major,
# raise VERSION (say to 0.1.0): it is the lowest version the next release may have.
#
#   Scripts/next-version.sh            # asks GitHub (gh api) for the releases
#   Scripts/next-version.sh 0.0.4 …    # or takes the existing tags as arguments (tests)
set -euo pipefail
cd "$(dirname "$0")/.."

minimum="$(tr -d '[:space:]' < VERSION)"
[[ "$minimum" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION must be X.Y.Z, not '$minimum'" >&2; exit 1; }

if [ $# -gt 0 ]; then
    tags="$(printf '%s\n' "$@")"
else
    tags="$(gh api "repos/${GITHUB_REPOSITORY:-NVMNovem/homerun}/releases?per_page=100" --jq '.[].tag_name')"
fi
latest="$(printf '%s\n' "$tags" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1 || true)"

if [ -z "$latest" ]; then
    echo "$minimum"
    exit 0
fi
IFS=. read -r major minor patch <<< "$latest"
next="$major.$minor.$((patch + 1))"
# VERSION wins when it is higher than the newest release plus one.
printf '%s\n%s\n' "$next" "$minimum" | sort -V | tail -1
