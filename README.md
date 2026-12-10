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
- 菜单「模型余额」：鼠标指向后展开 xAI / DeepSeek / MiniMax / Qwen / GLM 各家余额，点击某一行用 Chrome 打开对应的余额页面（未装 Chrome 则用默认浏览器）
- 开机自动运行（`SMAppService`，可在系统设置 › 通用 › 登录项 中管理）
- 内置 Sparkle 2 自动更新（EdDSA 签名校验，走 GitHub Releases）
- 原生 arm64，无第三方运行时依赖

## 模型余额

菜单栏图标 › 模型余额 › 余额查询设置…，填入各家密钥（保存在 macOS 钥匙串，非敏感的 Team ID 存在偏好设置里）。打开菜单时自动刷新，60 秒内不重复请求。

| 厂商 | 接口 | 需要填写 | 币种 | 余额页面 |
| --- | --- | --- | --- | --- |
| xAI | 官方 Management API：`GET .../prepaid/balance`（充值总额）+ `GET .../postpaid/invoice/preview`（本月已用 `prepaidCreditsUsed`）；剩余 = 充值总额 − 本月已用 | Management Key、Team ID | USD | console.x.ai |
| DeepSeek | 官方 `GET api.deepseek.com/user/balance` | API Key | 按返回（CNY/USD） | platform.deepseek.com/usage |
| MiniMax | `GET api.minimaxi.com/account/query_balance`（普通模型 API Key） | API Key | CNY | platform.minimaxi.com/user-center/payment/balance |
| Qwen（百炼） | 阿里云 BSS OpenAPI `QueryAccountBalance`（HMAC-SHA1 签名） | AccessKey ID / Secret，国内站或国际站 | 按返回 | usercenter2.aliyun.com/home |
| GLM（智谱） | 无官方接口；可选启用控制台的非官方接口 `query-customer-account-report` | API Key（并勾选启用） | CNY | bigmodel.cn/finance-center/finance/overview |

测试（离线，不需要密钥，不访问网络）：

```bash
./scripts/test.sh     # 构建后运行 DisplayKeep --balance-test
```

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
Resources/Info.plist    版本、更新源、公钥
Resources/AppIcon.icns  由脚本生成的图标
scripts/                构建、签名、DMG、发布、CI appcast
.github/workflows/      打标签自动发布
```

## 许可

MIT，见 [LICENSE](LICENSE)。
