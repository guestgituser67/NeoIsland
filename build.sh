#!/bin/zsh
# Builds NeoIsland.app with only the Command Line Tools, signs it for this Mac, and launches it.
#   ./build.sh              build and launch
#   ./build.sh --no-launch  build only
set -euo pipefail
cd "${0:A:h}"

APP="$PWD/build/NeoIsland.app"
BIN="$APP/Contents/MacOS/NeoIsland"
NEW="$PWD/build/NeoIsland.new"
TARGET="$(uname -m)-apple-macosx14.0"

if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Swift is missing. Run this once, then try again:  xcode-select --install"
    exit 1
fi

mkdir -p build
echo "Compiling..."
xcrun swiftc -O -swift-version 5 -target "$TARGET" -module-name NeoIsland \
    -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement \
    Sources/*.swift -o "$NEW"

# Only stop the old copy once the new one has compiled. Match by name, not by path, so a copy
# started before this folder was moved is stopped too.
if pkill -x -U "$UID" NeoIsland 2>/dev/null; then
    for _ in {1..20}; do pgrep -x -U "$UID" NeoIsland >/dev/null || break; sleep 0.1; done
fi

echo "Packaging..."
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/claude-hook.sh "$APP/Contents/Resources/"
mv -f "$NEW" "$BIN"

echo "Signing..."
# With a certificate of its own, the app keeps its permissions when it is rebuilt. See README.
IDENTITY="NeoIsland Local Signing"
security find-identity -p codesigning | grep -qF "\"$IDENTITY\"" || IDENTITY="-"
codesign --force --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "Built $APP"
if [[ "${1:-}" != "--no-launch" ]]; then
    open "$APP"
    echo "Launched. Look for the black pill at the top of the screen."
fi
