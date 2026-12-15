#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/CursorUsageMenuBar"
APP="$ROOT/dist/CursorUsageMenuBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/CursorUsageMenuBar"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Resources/CursorMenuIcon.png" ]; then
  cp "$ROOT/Resources/CursorMenuIcon.png" "$APP/Contents/Resources/CursorMenuIcon.png"
fi
if [ -f "$ROOT/Resources/AppLogo.icns" ]; then
  cp "$ROOT/Resources/AppLogo.icns" "$APP/Contents/Resources/AppLogo.icns"
fi
chmod +x "$APP/Contents/MacOS/CursorUsageMenuBar"
codesign --force --deep --sign - "$APP" 2>/dev/null || true
echo "Built: $APP"
