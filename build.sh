#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Sign on a local volume. Cloud-synced project folders can add Finder metadata during signing.
stage="$(mktemp -d "${TMPDIR:-/tmp}/window-layouts.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Window Layouts.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build
arch="$(uname -m)"
xcrun swiftc -swift-version 5 -target "$arch-apple-macos13.0" -parse-as-library -O -module-cache-path "${TMPDIR:-/tmp}/window-layouts-swift-cache" Sources/*.swift -o "$app/Contents/MacOS/WindowLayouts"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/WindowLayouts.icns "$app/Contents/Resources/"
# A consistent signer lets macOS recognize later builds as updates to this app.
identity="${WINDOW_LAYOUTS_SIGN_IDENTITY:-Apple Development}"
codesign --force --sign "$identity" --identifier com.wissamkazan.WindowLayouts "$app"
codesign --verify --strict "$app"
ditto --noextattr --norsrc "$app" 'build/Window Layouts.app'
ditto -c -k --keepParent --norsrc --noextattr "$app" "build/Window-Layouts-$arch.zip"
printf 'Built %s/build/Window Layouts.app\n' "$PWD"
