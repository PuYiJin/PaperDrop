#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="PaperDrop"
VERSION="2.1"
APP_BUNDLE="$ROOT_DIR/$APP_NAME.app"
DMG_PATH="$ROOT_DIR/${APP_NAME}-${VERSION}.dmg"
STAGE_DIR="/tmp/paperdrop-dmg-stage"

# 1. Build Universal (Apple Silicon + Intel) release app unless SKIP_BUILD=1
if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  UNIVERSAL=1 "$ROOT_DIR/build_app.sh"
fi

# 2. Prepare clean DMG staging directory
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"

cp -R "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat <<'EOF' > "$STAGE_DIR/首次打开说明.txt"
PaperDrop 安装与使用说明（macOS 14.0+，支持 Apple Silicon & Intel）
============================================================

1. 安装
   将左侧 PaperDrop.app 拖到右侧 Applications（应用程序）文件夹即可完成安装。

2. 首次打开若提示「无法验证开发者」或「已损坏」
   因未经过 Apple 付费开发者公证，请任选以下一种方式放行：
   - 方法 A：打开「系统设置 → 隐私与安全性」，滑到最下方点击「仍要打开」。
   - 方法 B：打开「终端」粘贴并回车：
     xattr -cr /Applications/PaperDrop.app

3. 开始使用
   - 启动后桌面右下角会出现悬浮毛玻璃小笔（无 Dock 图标，菜单栏顶部亦有小笔图标）。
   - 悬停小笔展开外圈；拖拽文字或图片到小笔可 AI 自动归类，拖到具体文件夹/子文件夹则按你的选择直存，原文与原图均 100% 无损保留在本地。
   - 点击顶部菜单栏小笔 →「模型与 API 设置…」：
     · 免费离线方案：直接点「一键免费配置本地 AI」即可自动安装 Ollama + 开源 Qwen3 模型（支持断点续传），无需注册与 API Key；
     · 云端方案：也可一键切换填入 Gemini / GPT / Claude / 豆包 / 千问 / Muse 的 API Key。
EOF

# 3. Create compressed read-only DMG (UDZO)
echo "Creating compressed DMG at $DMG_PATH..."
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

rm -rf "$STAGE_DIR"

echo "Packaged DMG successfully: $DMG_PATH"
ls -lh "$DMG_PATH"
