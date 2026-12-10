import AppKit
import ServiceManagement
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let keepAwake = KeepAwakeController()
    private let updater = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    private var statusItem: NSStatusItem!
    private var statusEntry: NSMenuItem!
    private var toggleItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!
    private var balanceRows: [BalanceProvider: NSMenuItem] = [:]
    private var balanceSettings: BalanceSettingsWindowController?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()
        setUpStatusItem()
        BalanceService.shared.onChange = { [weak self] in self?.refreshBalanceMenu() }
        _ = updater // Start Sparkle's automatic update checks.
        keepAwake.start()
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        keepAwake.stop()
    }

    // MARK: - Status item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = StatusIcon.image(active: keepAwake.isActive)
            button.imagePosition = .imageOnly
            button.toolTip = "DisplayKeep"
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        statusEntry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)
        menu.addItem(.separator())

        toggleItem = NSMenuItem(title: "", action: #selector(toggleKeepAwake(_:)), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        launchAtLoginItem = NSMenuItem(title: "开机自动运行", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let balanceItem = NSMenuItem(title: "模型余额", action: nil, keyEquivalent: "")
        balanceItem.submenu = makeBalanceSubmenu()
        menu.addItem(balanceItem)

        menu.addItem(.separator())

        let checkForUpdatesItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(checkForUpdates(_:)),
            keyEquivalent: ""
        )
        checkForUpdatesItem.target = self
        menu.addItem(checkForUpdatesItem)

        let aboutItem = NSMenuItem(title: "关于 DisplayKeep", action: #selector(showAbout(_:)), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 DisplayKeep", action: #selector(quit(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        refreshUI()
        BalanceService.shared.refresh(force: false)
        refreshBalanceMenu()
    }

    // MARK: - 模型余额

    private func makeBalanceSubmenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for provider in BalanceProvider.allCases {
            let row = NSMenuItem(title: provider.displayName, action: #selector(openBalancePage(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = provider.rawValue
            submenu.addItem(row)
            balanceRows[provider] = row
        }
        submenu.addItem(.separator())

        let refresh = NSMenuItem(title: "立即刷新", action: #selector(refreshBalances(_:)), keyEquivalent: "")
        refresh.target = self
        submenu.addItem(refresh)

        let settings = NSMenuItem(title: "余额查询设置…", action: #selector(showBalanceSettings(_:)), keyEquivalent: "")
        settings.target = self
        submenu.addItem(settings)
        return submenu
    }

    private func refreshBalanceMenu() {
        for provider in BalanceProvider.allCases {
            guard let row = balanceRows[provider] else { continue }
            let name = provider.displayName
            let tip: String
            switch BalanceService.shared.state(provider) {
            case .notConfigured:
                row.title = "\(name)：未配置"
                tip = "未配置，点击打开余额页面；可在「余额查询设置…」里填写密钥"
            case .unsupported:
                row.title = "\(name)：不支持查询"
                tip = "官方没有公开的余额接口，点击打开余额页面；也可在设置里启用非官方查询"
            case .loading:
                row.title = "\(name)：查询中…"
                tip = "点击打开余额页面"
            case .ok(let result):
                row.title = "\(name)：\(result.display)"
                tip = (result.note.map { $0 + "。" } ?? "") + "点击打开余额页面"
            case .failed(let message):
                row.title = "\(name)：查询失败"
                tip = "\(message)。点击打开余额页面"
            }
            row.toolTip = tip
        }
    }

    @objc private func openBalancePage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let provider = BalanceProvider(rawValue: raw) else { return }
        BrowserOpener.openInChrome(provider.pageURL())
    }

    @objc private func refreshBalances(_ sender: Any?) {
        BalanceService.shared.refresh(force: true)
    }

    @objc private func showBalanceSettings(_ sender: Any?) {
        if balanceSettings == nil { balanceSettings = BalanceSettingsWindowController() }
        balanceSettings?.show()
    }

    /// An accessory app has no main menu, so Cmd+C / Cmd+V would not reach text fields.
    private func installEditMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    private func refreshUI() {
        let active = keepAwake.isActive
        let dot = statusDot(active: active)

        statusEntry.title = active ? "保持唤醒中" : "已暂停"
        statusEntry.image = dot
        toggleItem.title = active ? "暂停保持唤醒" : "恢复保持唤醒"

        let loginState = LaunchAtLogin.state
        launchAtLoginItem.state = loginState == .enabled ? .on : .off
        launchAtLoginItem.title = loginState == .requiresApproval ? "开机自动运行（需在系统设置中允许）" : "开机自动运行"

        if let button = statusItem.button {
            button.image = StatusIcon.image(active: active)
            button.toolTip = active ? "DisplayKeep — 保持唤醒中" : "DisplayKeep — 已暂停"
        }
    }

    private func statusDot(active: Bool) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: 8, height: 8)
        let path = NSBezierPath(ovalIn: rect)
        (active ? NSColor.systemGreen : NSColor.systemOrange).setFill()
        path.fill()
        image.unlockFocus()
        return image
    }

    // MARK: - Actions

    @objc private func toggleKeepAwake(_ sender: Any?) {
        if keepAwake.isActive {
            keepAwake.stop()
        } else if !keepAwake.start() {
            presentError(
                title: "无法保持 Mac 唤醒",
                message: "系统拒绝了防睡眠断言。请确认应用安装在「应用程序」文件夹中，然后重试。"
            )
        }
        refreshUI()
    }

    @objc private func toggleLaunchAtLogin(_ sender: Any?) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try LaunchAtLogin.disable()
            } else {
                try LaunchAtLogin.enable()
            }
        } catch {
            presentError(
                title: "无法更新开机启动设置",
                message: "\(error.localizedDescription)\n\n请将 DisplayKeep 移动到「应用程序」文件夹后再试。"
            )
            refreshUI()
            return
        }

        switch LaunchAtLogin.state {
        case .requiresApproval:
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "需要你的允许"
            alert.informativeText = "macOS 需要你在「系统设置 › 通用 › 登录项」中允许 DisplayKeep 在登录时运行。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                LaunchAtLogin.openSystemSettings()
            }
        case .notFound:
            presentError(
                title: "无法添加登录项",
                message: "请先把 DisplayKeep 安装到「应用程序」文件夹，再打开该开关。"
            )
        default:
            break
        }
        refreshUI()
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        updater.checkForUpdates(sender)
    }

    @objc private func showAbout(_ sender: Any?) {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"

        let credits = NSMutableAttributedString(
            string: "让 Mac 保持唤醒（等效于 caffeinate -i -m -s）。\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        credits.append(NSAttributedString(
            string: "github.com/zhangjiongai-debug/DisplayKeep",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.linkColor,
                .link: URL(string: "https://github.com/zhangjiongai-debug/DisplayKeep")!,
            ]
        ))

        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "DisplayKeep",
            .applicationVersion: shortVersion,
            .version: "版本 \(shortVersion)（\(build)）",
            .credits: credits,
        ])
    }

    @objc private func quit(_ sender: Any?) {
        keepAwake.stop()
        NSApp.terminate(sender)
    }

    // MARK: - Helpers

    private func presentError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
