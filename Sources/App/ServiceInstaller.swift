import AppKit
import Foundation
import Security
import os

/// Installs / uninstalls `DisplayKeep --daemon` as a LaunchDaemon with a single
/// administrator prompt. The daemon runs from a root-owned copy of this app bundle
/// so root never executes a file the user can modify.
enum ServiceInstaller {
    private static let log = Logger(subsystem: "com.displaykeep.app", category: "installer")

    @discardableResult
    static func installInteractive(reinstall: Bool) -> Bool {
        let explain = NSAlert()
        explain.alertStyle = .informational
        explain.messageText = reinstall ? "需要更新 DisplayKeep 后台服务" : "需要安装 DisplayKeep 后台服务"
        explain.informativeText = """
「合盖保持唤醒」会把 DisplayKeep 自身复制一份到「/Library/Application Support/DisplayKeep」，作为后台服务（LaunchDaemon）以管理员权限运行。

它只用于开关「合盖时禁止睡眠」这一项系统设置，并且只在接电源时生效：拔掉电源、关闭开关、暂停保持唤醒、退出 DisplayKeep 或 DisplayKeep 无响应时，都会自动恢复正常睡眠；每次开机也会先恢复正常睡眠。

接下来系统会要求输入一次管理员密码。之后可在菜单中「卸载后台服务」。
"""
        explain.addButton(withTitle: "继续")
        explain.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard explain.runModal() == .alertFirstButtonReturn else { return false }

        guard let requirement = ownRequirementString() else {
            alert("无法读取 DisplayKeep 的代码签名", "请重新下载安装 DisplayKeep 后再试。")
            return false
        }

        do {
            try runAsAdmin(installScript(requirement: requirement))
        } catch {
            log.error("install failed: \(String(describing: error), privacy: .public)")
            alert("安装后台服务失败", error.localizedDescription)
            return false
        }

        for _ in 0..<30 {
            if DaemonClient.isUsable() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        alert("后台服务未响应", "已安装，但暂时连不上后台服务。请稍后再打开开关，或重启 Mac 后再试。")
        return false
    }

    @discardableResult
    static func uninstallInteractive() -> Bool {
        let confirm = NSAlert()
        confirm.alertStyle = .informational
        confirm.messageText = "卸载 DisplayKeep 后台服务？"
        confirm.informativeText = "卸载后会恢复正常睡眠设置，「合盖保持唤醒」将不可用，直到再次开启时重新安装。需要输入一次管理员密码。"
        confirm.addButton(withTitle: "卸载")
        confirm.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard confirm.runModal() == .alertFirstButtonReturn else { return false }

        try? DaemonClient.disable()
        do {
            try runAsAdmin(uninstallScript())
            return true
        } catch {
            alert("卸载后台服务失败", error.localizedDescription)
            return false
        }
    }

    // MARK: - Scripts (install infrastructure only; the feature itself uses IOKit)

    private static func q(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static var plistXML: String {
        """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>Label</key><string>\(ServiceConfig.label)</string>
<key>ProgramArguments</key><array><string>\(ServiceConfig.rootExecutablePath)</string><string>\(ServiceConfig.daemonFlag)</string></array>
<key>AssociatedBundleIdentifiers</key><array><string>com.displaykeep.app</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ProcessType</key><string>Background</string>
</dict>
</plist>
"""
    }

    /// Lines shared by install and uninstall: stop + remove the 1.0.5 helper and
    /// the current daemon. Stopping a daemon sends SIGTERM, on which it restores sleep.
    private static var removeLines: [String] {
        [
            "/bin/launchctl bootout system/\(ServiceConfig.legacyLabel) 2>/dev/null || true",
            "rm -f \(q(ServiceConfig.legacyPlist)) \(q(ServiceConfig.legacyBinary))",
            "rm -f /var/run/com.displaykeep.helper.sock",
            "/bin/launchctl bootout system/\(ServiceConfig.label) 2>/dev/null || true",
        ]
    }

    static func installScript(requirement: String) -> String {
        let src = Bundle.main.bundleURL.path
        let dir = ServiceConfig.rootDirectory
        let dst = ServiceConfig.rootAppPath
        let tmp = dst + ".new"
        let plist = ServiceConfig.launchDaemonPath
        return (["set -e"] + removeLines + [
            "mkdir -p \(q(dir))",
            "chown root:wheel \(q(dir))",
            "chmod 755 \(q(dir))",
            "rm -rf \(q(tmp))",
            "/usr/bin/ditto \(q(src)) \(q(tmp))",
            "chown -R root:wheel \(q(tmp))",
            "chmod -R go-w \(q(tmp))",
            // Refuse a copy that is not the same signed DisplayKeep that asked for it.
            "/usr/bin/codesign --verify --deep --strict -R=\(q(requirement)) \(q(tmp))",
            "rm -rf \(q(dst))",
            "mv \(q(tmp)) \(q(dst))",
            "printf '%s' \(q(plistXML)) > \(q(plist))",
            "chown root:wheel \(q(plist))",
            "chmod 644 \(q(plist))",
            "/bin/launchctl bootstrap system \(q(plist))",
            "/bin/launchctl enable system/\(ServiceConfig.label)",
        ]).joined(separator: "\n")
    }

    static func uninstallScript() -> String {
        (removeLines + [
            "rm -f \(q(ServiceConfig.launchDaemonPath))",
            "rm -rf \(q(ServiceConfig.rootDirectory))",
            "rm -f \(q(ServiceConfig.socketPath))",
        ]).joined(separator: "\n")
    }

    private static func runAsAdmin(_ script: String) throws {
        let escaped = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        guard let apple = NSAppleScript(source: source) else {
            throw NSError(domain: "DisplayKeep", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建授权脚本。"])
        }
        apple.executeAndReturnError(&error)
        if let error {
            let msg = error[NSAppleScript.errorMessage] as? String ?? "管理员授权失败或已取消。"
            throw NSError(domain: "DisplayKeep", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private static func ownRequirementString() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var req: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &req) == errSecSuccess, let req,
              SecRequirementCopyString(req, [], &text) == errSecSuccess, let text
        else { return nil }
        return text as String
    }

    private static func alert(_ title: String, _ message: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}
