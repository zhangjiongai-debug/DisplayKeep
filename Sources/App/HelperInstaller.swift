import AppKit
import Foundation
import os

/// Installs the privileged helper once with an admin-password prompt (osascript).
enum HelperInstaller {
    private static let log = Logger(subsystem: "com.displaykeep.app", category: "helper-installer")

    /// Bundled helper binary path inside DisplayKeep.app.
    static var bundledHelperURL: URL? {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchServices/com.displaykeep.app.helper")
    }

    static func needsInstall() -> Bool {
        if !HelperClient.isInstalled { return true }
        // Installed but not responding — try a ping; failure means reinstall/restart.
        do {
            try HelperClient.ping()
            return false
        } catch {
            return true
        }
    }

    /// Presents a Chinese explanation, then an admin password dialog via osascript.
    /// Returns true when the helper is reachable afterwards.
    @discardableResult
    static func installInteractive() -> Bool {
        guard let bundled = bundledHelperURL, FileManager.default.isExecutableFile(atPath: bundled.path) else {
            presentAlert(
                title: "找不到辅助程序",
                message: "应用包内缺少 com.displaykeep.app.helper。请重新安装 DisplayKeep 后再试。"
            )
            return false
        }

        let explain = NSAlert()
        explain.alertStyle = .informational
        explain.messageText = "需要安装系统辅助程序"
        explain.informativeText = """
「合盖保持唤醒」需要安装一个以管理员权限运行的辅助程序，仅用于执行：
pmset -a disablesleep 1 / 0

接下来系统会要求输入一次管理员密码；之后开关无需再输入。

辅助程序会在开机时自动恢复睡眠设置，并在 DisplayKeep 退出或无响应时取消合盖防睡眠。该功能仅在接电源时生效。
"""
        explain.addButton(withTitle: "继续")
        explain.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard explain.runModal() == .alertFirstButtonReturn else { return false }

        do {
            try runElevatedInstall(helperSource: bundled)
        } catch {
            log.error("helper install failed: \(String(describing: error), privacy: .public)")
            presentAlert(
                title: "安装辅助程序失败",
                message: error.localizedDescription
            )
            return false
        }

        // Give launchd a moment to start the helper.
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.15)
            if (try? HelperClient.ping()) != nil {
                return true
            }
        }
        presentAlert(
            title: "辅助程序未响应",
            message: "已尝试安装，但暂时连不上辅助程序。请再试一次，或重启 Mac 后再打开此开关。"
        )
        return false
    }

    private static func runElevatedInstall(helperSource: URL) throws {
        let src = helperSource.path
        let dst = HelperClient.helperInstallPath
        let plist = HelperClient.launchDaemonPath

        // Build a single shell script. Paths are interpolated from known constants /
        // the bundled helper path (no user input).
        let script = """
set -euo pipefail
mkdir -p /Library/PrivilegedHelperTools
cp '\(escapeSh(src))' '\(escapeSh(dst))'
chown root:wheel '\(escapeSh(dst))'
chmod 755 '\(escapeSh(dst))'
cat > '\(escapeSh(plist))' <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>com.displaykeep.app.helper</string>
	<key>ProgramArguments</key>
	<array>
		<string>/Library/PrivilegedHelperTools/com.displaykeep.app.helper</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>StandardErrorPath</key>
	<string>/var/log/com.displaykeep.app.helper.err.log</string>
</dict>
</plist>
PLIST
chown root:wheel '\(escapeSh(plist))'
chmod 644 '\(escapeSh(plist))'
/bin/launchctl bootout system '\(escapeSh(plist))' 2>/dev/null || true
/bin/launchctl bootstrap system '\(escapeSh(plist))'
/bin/launchctl enable system/com.displaykeep.app.helper
/bin/launchctl kickstart -k system/com.displaykeep.app.helper
"""

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("displaykeep-helper-install-\(UUID().uuidString).sh")
        try script.write(to: temp, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.path)
        defer { try? FileManager.default.removeItem(at: temp) }

        // osascript prompts for an admin password once.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let appleScript = "do shell script \"bash \(escapeSh(temp.path))\" with administrator privileges"
        process.arguments = ["-e", appleScript]
        let errPipe = Pipe()
        process.standardOutput = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw NSError(
                domain: "DisplayKeep.HelperInstaller",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: errText.isEmpty ? "管理员授权失败或安装脚本出错。" : errText]
            )
        }
    }

    private static func escapeSh(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "'\\''")
    }

    private static func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
