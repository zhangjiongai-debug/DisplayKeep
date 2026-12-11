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
- **合盖保持唤醒**（可选）：合盖且无外接屏时也不睡眠。普通电源断言挡不住合盖睡眠，因此由 DisplayKeep 自身以后台服务模式（`DisplayKeep --daemon`，LaunchDaemon，root）通过 IOKit 原生设置系统的 `SleepDisabled`，不调用 `pmset` 或任何外部命令。**仅在接电源时生效**，拔掉电源自动取消；接回电源后若开关仍开着会自动恢复。首次开启需输入一次管理员密码；菜单「卸载后台服务…」可移除并恢复正常睡眠。
- 开机自动运行（`SMAppService`，可在系统设置 › 通用 › 登录项 中管理）
- 内置 Sparkle 2 自动更新（EdDSA 签名校验，走 GitHub Releases）
- 原生 arm64，无第三方运行时依赖

### 合盖保持唤醒的实现与安全机制

- **同一个可执行文件**：没有单独的辅助程序。安装时把整个 `DisplayKeep.app` 复制到 `/Library/Application Support/DisplayKeep/DisplayKeep.app`（root:wheel，不可被普通用户写入），复制后用 `codesign -R` 校验与当前应用签名一致，再注册 `/Library/LaunchDaemons/com.displaykeep.app.daemon.plist` 运行 `DisplayKeep --daemon`。root 永远不会执行用户可写的文件。
- **原生 IOKit**：`IOPMSetSystemPowerSetting("SleepDisabled", …)` 设置，`IOPMCopySystemPowerSettings` 回读校验（与 `pmset disablesleep` 是同一项设置）。
- **IPC 鉴权**：本地 socket `/var/run/com.displaykeep.daemon.sock`，每个连接都校验对方 uid 必须是当前控制台用户（或 root），并用 audit token + `SecCodeCheckValidity` 校验对方进程满足后台服务自身的 designated requirement（`com.displaykeep.app` + 固定签名证书）。
- **后台服务自己检查电源**：拒绝在电池供电时开启，并监听电源变化，拔电即恢复。
- **恢复正常睡眠的时机**：关闭开关、暂停保持唤醒、退出 DisplayKeep、拔掉电源、约 45 秒收不到心跳（崩溃 / 强杀 / 注销）、后台服务启动（开机）、后台服务收到 SIGTERM（卸载 / 停止）。
- **升级**：协议版本不匹配或签名不符时，下次开启会提示重新安装后台服务；否则旧副本继续工作。安装时会自动移除 1.0.5 的旧辅助程序 `com.displaykeep.app.helper`。

查看当前状态（只读）：

```bash
pmset -g | grep -i SleepDisabled      # 无输出或 0 = 正常睡眠；1 = 合盖不睡
sudo launchctl print system/com.displaykeep.app.daemon | head
```

请勿在功能开启时把接着电源的 Mac 合盖装进包里。

## 安装

从 [Releases](https://github.com/zhangjiongai-debug/DisplayKeep/releases/latest) 下载 `DisplayKeep.dmg`，把应用拖进「应用程序」。

首次打开若提示「无法验证开发者」，在 Finder 中右键应用 →「打开」，或到「系统设置 › 隐私与安全性」点「仍要打开」。

## 本地构建

只需要 Command Line Tools（无需 Xcode 工程）：

```bash
./scripts/build_app.sh     # -> dist/DisplayKeep.app
./scripts/create_dmg.sh    # -> dist/DisplayKeep.dmg
```

首次构建会自动下载 Sparkle 2.10.1 到 `.build/`，并从 `scripts/make_icon.swift` 生成图标。

验证：

```bash
./dist/DisplayKeep.app/Contents/MacOS/DisplayKeep --version
./dist/DisplayKeep.app/Contents/MacOS/DisplayKeep --self-test   # 断言创建/暂停/恢复 + IOKit 符号检查（只读）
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
Sources/App/            应用源码（菜单栏应用 + `--daemon` 后台服务模式）
Resources/Info.plist    版本、更新源、公钥
Resources/AppIcon.icns  由脚本生成的图标
scripts/                构建、签名、DMG、发布、CI appcast
.github/workflows/      打标签自动发布
```

## 许可

MIT，见 [LICENSE](LICENSE)。
