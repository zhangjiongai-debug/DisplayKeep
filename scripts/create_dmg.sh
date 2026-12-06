#!/bin/bash
# Package dist/DisplayKeep.app into dist/DisplayKeep.dmg with an Applications
# shortcut and a short Chinese read-me.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/DisplayKeep.app"
DMG="$ROOT/dist/DisplayKeep.dmg"
STAGING="$ROOT/.build/dmg-root"

if [ ! -d "$APP" ]; then
    "$ROOT/scripts/build_app.sh"
fi

rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
cat > "$STAGING/安装说明.txt" <<'TXT'
DisplayKeep — 让 Mac 保持唤醒

1. 将「DisplayKeep.app」拖入 Applications（应用程序）文件夹。
2. 从「应用程序」启动 DisplayKeep。
3. 首次打开若提示「无法验证开发者」，请在 Finder 中右键应用 →「打开」，
   或到「系统设置 › 隐私与安全性」中点击「仍要打开」。
4. 程序只会在屏幕顶部菜单栏显示一个小图标，不会出现在 Dock 中。

菜单功能：
  暂停 / 恢复保持唤醒
  开机自动运行
  检查更新…
  退出 DisplayKeep

功能等效于命令：caffeinate -i -m -s
（系统空闲时不休眠、磁盘空闲时不休眠、不休眠；不阻止屏幕熄灭）

项目主页：https://github.com/zhangjiongai-debug/DisplayKeep
TXT

rm -f "$DMG"
hdiutil create -volname "DisplayKeep" -srcfolder "$STAGING" -ov -format UDZO -imagekey zlib-level=9 "$DMG"
codesign --force --sign - "$DMG" >/dev/null 2>&1 || true
hdiutil verify "$DMG"
echo ""
echo "Built: $DMG"
ls -lh "$DMG"
