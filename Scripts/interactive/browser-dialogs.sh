#!/bin/bash
# Foreground UI tests for a logged-in Mac with Accessibility permission.
set -euo pipefail
cd "$(dirname "$0")/../.."
source_app="${1:-.dist/VeloDrop.app}"
mkdir -p .build
root="$(mktemp -d "$PWD/.build/dialog-check.XXXXXX")"
root="$(cd "$root" && pwd -P)"
app="$root/Dialogs.app"
bid="com.amayakite.velodrop.dialog-check-$(uuidgen | tr '[:upper:]' '[:lower:]')"
cleanup() {
    # A cold launch by the bridge is independent of the browser test process.
    for pid in $(ps -axo pid=,comm= | awk -v target="$app/Contents/MacOS/VeloDrop" '{pid=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == target) print pid}'); do
        kill "$pid" 2>/dev/null || true
    done
    defaults delete "$bid" >/dev/null 2>&1 || true
    rm -rf "$root"
}
trap cleanup EXIT
ditto "$source_app" "$app"
plutil -replace CFBundleIdentifier -string "$bid" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
defaults write "$bid" AppleLanguages -array en
defaults write "$bid" welcomeCompleted -bool YES
swiftc Scripts/interactive/dialog-probe.swift -o "$root/dialog-probe"
"$root/dialog-probe" --preflight
export VELODROP_DIALOG_PROBE="$root/dialog-probe"
bash Scripts/browser-checks.sh "$app"
