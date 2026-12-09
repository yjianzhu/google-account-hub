#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"

if [[ "$CONFIG" != "debug" && "$CONFIG" != "release" ]]; then
  echo "Usage: $0 [debug|release]" >&2
  exit 1
fi

cd "$ROOT_DIR"

echo "==> Building GoogleAccountHub ($CONFIG)..."
swift build -c "$CONFIG" --product GoogleAccountHub

BIN_PATH="$ROOT_DIR/.build/$CONFIG/GoogleAccountHub"
if [[ ! -f "$BIN_PATH" ]]; then
  BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/GoogleAccountHub"
fi

APP_DIR="$ROOT_DIR/build/GoogleAccountHub.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/GoogleAccountHub"
chmod +x "$MACOS_DIR/GoogleAccountHub"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>GoogleAccountHub</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.GoogleAccountHub</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Google Account Hub</string>
    <key>CFBundleDisplayName</key>
    <string>Google Account Hub</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "==> Applying local ad-hoc code signature..."
codesign --force --deep --sign - "$APP_DIR"

echo ""
echo "Done! Launch with:"
echo "  open \"$APP_DIR\""
