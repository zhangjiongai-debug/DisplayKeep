import Foundation
import Darwin

/// Constants shared by the menu-bar app and `DisplayKeep --daemon`.
enum ServiceConfig {
    static let label = "com.displaykeep.app.daemon"
    /// Bump when the socket protocol changes; the app asks for a reinstall on mismatch.
    static let protocolVersion = 2
    static let socketPath = "/var/run/com.displaykeep.daemon.sock"
    static let launchDaemonPath = "/Library/LaunchDaemons/com.displaykeep.app.daemon.plist"
    static let rootDirectory = "/Library/Application Support/DisplayKeep"
    static let rootAppPath = "/Library/Application Support/DisplayKeep/DisplayKeep.app"
    static let rootExecutablePath = rootAppPath + "/Contents/MacOS/DisplayKeep"
    static let daemonFlag = "--daemon"
    static let watchdogSeconds: TimeInterval = 45

    // 1.0.5 separate helper (removed on install/uninstall).
    static let legacyLabel = "com.displaykeep.app.helper"
    static let legacyPlist = "/Library/LaunchDaemons/com.displaykeep.app.helper.plist"
    static let legacyBinary = "/Library/PrivilegedHelperTools/com.displaykeep.app.helper"

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }
}

/// Unix-socket helpers (no external processes).
enum UnixSocket {
    static func makeAddress(_ path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for i in 0..<min(bytes.count, maxLen) {
                raw[i] = UInt8(bitPattern: bytes[i])
            }
        }
        return addr
    }

    static func setTimeouts(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    static func writeLine(_ fd: Int32, _ text: String) {
        let data = Array((text + "\n").utf8)
        _ = data.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) }
    }

    /// Reads one newline-terminated line (max 512 bytes).
    static func readLine(_ fd: Int32) -> String? {
        var collected: [UInt8] = []
        var byte: UInt8 = 0
        while collected.count < 512 {
            let n = read(fd, &byte, 1)
            if n <= 0 { break }
            if byte == 0x0A { return String(decoding: collected, as: UTF8.self) }
            collected.append(byte)
        }
        return collected.isEmpty ? nil : String(decoding: collected, as: UTF8.self)
    }
}
