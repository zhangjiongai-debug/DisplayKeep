import AppKit

// Root background service mode (launched by launchd from the root-owned copy).
if CommandLine.arguments.contains(ServiceConfig.daemonFlag) {
    DaemonMain.run()
}

// Hidden diagnostics mode (used by CI / local verification).
if CommandLine.arguments.contains("--self-test") {
    SelfTest.run()
}

if CommandLine.arguments.contains("--version") {
    let info = Bundle.main.infoDictionary
    let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    let build = info?["CFBundleVersion"] as? String ?? "1"
    print("DisplayKeep \(shortVersion) (\(build))")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
