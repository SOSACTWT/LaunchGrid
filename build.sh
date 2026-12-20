#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
swift build --disable-sandbox --manifest-cache local -c release
bin=$(swift build --disable-sandbox --manifest-cache local -c release --show-bin-path)
app="$PWD/dist/LaunchGrid.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
install -m 755 "$bin/LaunchPad" "$app/Contents/MacOS/LaunchPad"
install -m 755 "$bin/LaunchGridRecovery" "$app/Contents/Helpers/LaunchGridRecovery"
codesign --force --sign - "$app/Contents/Helpers/LaunchGridRecovery"
install -m 644 Packaging/Info.plist "$app/Contents/Info.plist"
install -m 644 Packaging/LaunchGrid.icns "$app/Contents/Resources/LaunchGrid.icns"
install -m 644 LICENSE NOTICE "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
echo "$app"
