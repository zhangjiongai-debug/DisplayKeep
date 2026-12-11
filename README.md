# DisplayKeep

让 Mac 保持唤醒的轻量菜单栏工具（Apple 芯片 / macOS 13+）。

功能等效于终端里的：

```bash
caffeinate -i -m -s
```

- **-i** 系统空闲时不睡眠
- **-m** 磁盘空闲时不睡眠
- **-s** 接电源时不睡眠（不阻止屏幕熄灭）

DisplayKeep 只驻留在菜单栏（`LSUIElement`，无 Dock 图标），启动后立即生效，退出时释放所有电源断言。

## 功能

- 菜单栏图标实时显示状态：⚡ 保持唤醒 / ⏸ 已暂停
- 一键暂停 / 恢复
- **合盖保持唤醒**（可选）：合盖且无外接屏时也不睡眠。通过系统设置 `pmset disablesleep` 实现（普通电源断言挡不住合盖睡眠）。**仅在接电源时生效**，拔掉电源会自动取消；接回电源后若开关仍开着会自动恢复。首次开启需输入一次管理员密码，安装一个 LaunchDaemon 辅助程序。
- 开机自动运行（`SMAppService`，可在系统设置 › 通用 › 登录项 中管理）
- 内置 Sparkle 2 自动更新（EdDSA 签名校验，走 GitHub Releases）
- 原生 arm64，无第三方运行时依赖

### 合盖保持唤醒的安全机制

`disablesleep` 会跨重启残留，因此辅助程序会：

1. **开机 / 辅助程序启动时**强制 `pmset -a disablesleep 0`
2. **关闭开关、暂停保持唤醒、退出 DisplayKeep**时恢复为 0
3. **心跳超时（约 45 秒无响应）**时自动恢复为 0（覆盖崩溃、强杀）

请勿在合盖装进包里且该功能开启时长时间离开（接电源时机会发热）。拔掉电源会自动取消。

## 安装

从 [Releases](https://github.com/zhangjiongai-debug/DisplayKeep/releases/latest) 下载 `DisplayKeep.dmg`，把应用拖进「应用程序」。

首次打开若提示「无法验证开发者」，在 Finder 中右键应用 →「打开」，或到「系统设置 › 隐私与安全性」点「仍要打开」。

## 本地构建

只需要 Command Line Tools（无需 Xcode 工程）：

```bash
./scripts/build_app.sh     # -> dist/DisplayKeep.app（含辅助程序）
./scripts/create_dmg.sh    # -> dist/DisplayKeep.dmg
```

首次构建会自动下载 Sparkle 2.10.1 到 `.build/`，并从 `scripts/make_icon.swift` 生成图标。

验证：

```bash
./dist/DisplayKeep.app/Contents/MacOS/DisplayKeep --version
./dist/DisplayKeep.app/Contents/MacOS/DisplayKeep --self-test   # 断言创建/暂停/恢复
pmset -g assertions | grep -i displaykeep
```

## 发布更新

版本号只在 `Resources/Info.plist` 里维护。发布一条命令：

```bash
./scripts/release.sh          # 1.0.0 -> 1.0.1
./scripts/release.sh 1.0.1    # 指定版本
```

它会提交版本号、打 `v*` 标签并推送。GitHub Actions 随后：

1. 导入固定的自签名代码签名证书（`MACOS_CERT_P12` / `MACOS_CERT_PASSWORD`）
2. 交叉编译 arm64 应用并签名（稳定 designated requirement）
3. 生成 DMG
4. 用 `SPARKLE_PRIVATE_KEY` 做 EdDSA 签名，生成 `appcast.xml`
5. 创建 GitHub Release，上传 `DisplayKeep.dmg` 与 `appcast.xml`

更新源：

```
https://github.com/zhangjiongai-debug/DisplayKeep/releases/latest/download/appcast.xml
```

### 密钥

- Sparkle EdDSA 公钥写在 `Info.plist` 的 `SUPublicEDKey`。私钥只存在于 GitHub Actions secret `SPARKLE_PRIVATE_KEY` 和本机备份，绝不提交。
- 代码签名使用自签名证书，公钥固定，因此每次更新的 designated requirement 不变。
- 更新包由 Sparkle 用 EdDSA 校验；若签名不匹配，Sparkle 拒绝安装。

## 目录

```
Sources/App/            应用源码（AppKit + IOKit + ServiceManagement + Sparkle）
Sources/Helper/         合盖防睡眠特权辅助程序（LaunchDaemon）
Resources/Info.plist    版本、更新源、公钥
Resources/AppIcon.icns  由脚本生成的图标
scripts/                构建、签名、DMG、发布、CI appcast
.github/workflows/      打标签自动发布
```

## 许可

MIT，见 [LICENSE](LICENSE)。
