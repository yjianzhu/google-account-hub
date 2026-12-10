#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
EXT_ID="${1:-}"

if [[ -z "$EXT_ID" ]]; then
  echo "Usage: $0 <CHROME_EXTENSION_ID>" >&2
  echo "" >&2
  echo "步骤：" >&2
  echo "  1. 在 Chrome / Arc / Edge 打开 chrome://extensions，开启「开发者模式」" >&2
  echo "  2. 点击「加载已解压的扩展程序」，选择目录：$ROOT_DIR/browser-extension" >&2
  echo "  3. 复制卡片上的扩展 ID（32位字母），再运行本脚本：" >&2
  echo "     $0 <扩展ID>" >&2
  exit 1
fi

BRIDGE_BIN="$ROOT_DIR/build/GoogleAccountHub.app/Contents/MacOS/gahub-bridge"
if [[ ! -x "$BRIDGE_BIN" ]]; then
  echo "未找到 $BRIDGE_BIN，正在先构建 .app 与 gahub-bridge..."
  "$ROOT_DIR/scripts/bundle_app.sh" debug
fi

HOST_NAME="com.local.googleaccounthub.bridge"
MANIFEST_CONTENT="$(cat <<JSON
{
  "name": "$HOST_NAME",
  "description": "Google Account Hub Native Messaging Bridge",
  "path": "$BRIDGE_BIN",
  "type": "stdio",
  "allowed_origins": [
    "chrome-extension://$EXT_ID/"
  ]
}
JSON
)"

TARGET_DIRS=(
  "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
  "$HOME/Library/Application Support/Arc/User Data/NativeMessagingHosts"
  "$HOME/Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts"
  "$HOME/Library/Application Support/Microsoft Edge/NativeMessagingHosts"
  "$HOME/Library/Application Support/Chromium/NativeMessagingHosts"
)

INSTALLED=0
for dir in "${TARGET_DIRS[@]}"; do
  parent="$(dirname "$dir")"
  if [[ -d "$parent" ]]; then
    mkdir -p "$dir"
    printf '%s\n' "$MANIFEST_CONTENT" > "$dir/$HOST_NAME.json"
    echo "Registered Native Messaging host -> $dir/$HOST_NAME.json"
    INSTALLED=$((INSTALLED + 1))
  fi
done

if [[ "$INSTALLED" -eq 0 ]]; then
  # Ensure Chrome default path exists even if browser not yet launched
  mkdir -p "${TARGET_DIRS[0]}"
  printf '%s\n' "$MANIFEST_CONTENT" > "${TARGET_DIRS[0]}/$HOST_NAME.json"
  echo "Registered Native Messaging host -> ${TARGET_DIRS[0]}/$HOST_NAME.json"
fi

echo ""
echo "完成！现在刷新已打开的 Google One / Payments / Families 页面，点击浏览器右上角「Google Account Hub Bridge」扩展图标即可一键同步。"
