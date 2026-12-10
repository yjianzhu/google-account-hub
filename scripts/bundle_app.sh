#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"

if [[ "$CONFIG" != "debug" && "$CONFIG" != "release" ]]; then
  echo "Usage: $0 [debug|release]" >&2
  exit 1
fi

cd "$ROOT_DIR"

echo "==> Building GoogleAccountHub & gahub-bridge ($CONFIG)..."
swift build -c "$CONFIG" --product GoogleAccountHub
swift build -c "$CONFIG" --product gahub-bridge

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/GoogleAccountHub"
BRIDGE_PATH="$BIN_DIR/gahub-bridge"

APP_DIR="$ROOT_DIR/build/GoogleAccountHub.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp -R "$ROOT_DIR/browser-extension" "$RESOURCES_DIR/browser-extension"
cp "$BIN_PATH" "$MACOS_DIR/GoogleAccountHub"
cp "$BRIDGE_PATH" "$MACOS_DIR/gahub-bridge"
chmod +x "$MACOS_DIR/GoogleAccountHub" "$MACOS_DIR/gahub-bridge"

# Generate native macOS AppIcon.icns
TMP_ICON_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_ICON_DIR"' EXIT
ICON_1024="$TMP_ICON_DIR/icon_1024.png"
ICONSET_DIR="$TMP_ICON_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

echo "==> Generating native macOS AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICON_1024"
for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$ICON_1024" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  sips -z "$sz2" "$sz2" "$ICON_1024" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

# Bundle local Desktop OAuth JSON (gitignored in both local/ and build/) for zero-friction 1-click browser login
OAUTH_LOCAL_JSON=""
for candidate in "$ROOT_DIR"/local/client_secret*.json; do
  if [[ -f "$candidate" ]]; then
    OAUTH_LOCAL_JSON="$candidate"
    break
  fi
done
if [[ -n "$OAUTH_LOCAL_JSON" ]]; then
  echo "==> Bundling local OAuth Desktop config into local .app Resources (gitignored)..."
  cp "$OAUTH_LOCAL_JSON" "$RESOURCES_DIR/oauth_client.json"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>GoogleAccountHub</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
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
    <string>0.1.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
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
