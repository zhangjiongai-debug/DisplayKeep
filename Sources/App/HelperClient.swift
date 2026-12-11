import Foundation
import Darwin

/// Tiny client for the root helper over `/var/run/com.displaykeep.helper.sock`.
enum HelperClient {
    static let socketPath = "/var/run/com.displaykeep.helper.sock"
    static let helperLabel = "com.displaykeep.app.helper"
    static let helperInstallPath = "/Library/PrivilegedHelperTools/com.displaykeep.app.helper"
    static let launchDaemonPath = "/Library/LaunchDaemons/com.displaykeep.app.helper.plist"

    enum ClientError: Error {
        case notInstalled
        case connectFailed
        case badResponse(String)
    }

    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: helperInstallPath)
            && FileManager.default.fileExists(atPath: launchDaemonPath)
    }

    /// Sends one command and returns the reply line (without trailing newline).
    @discardableResult
    static func send(_ command: String, timeoutSeconds: Double = 3) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ClientError.connectFailed }
        defer { close(fd) }

        // Bound the connect/read so a missing daemon cannot hang the menu.
        var tv = timeval(tv_sec: time_t(timeoutSeconds), tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            let count = min(pathBytes.count, maxLen)
            for i in 0..<count {
                raw[i] = UInt8(bitPattern: pathBytes[i])
            }
        }

        let connected: Bool = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard connected else {
            if !isInstalled { throw ClientError.notInstalled }
            throw ClientError.connectFailed
        }

        let payload = Data((command.uppercased() + "\n").utf8)
        let written: Int = payload.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return write(fd, base, payload.count)
        }
        guard written == payload.count else { throw ClientError.connectFailed }

        var buffer = [UInt8](repeating: 0, count: 256)
        let n = read(fd, &buffer, buffer.count)
        guard n > 0 else { throw ClientError.connectFailed }
        let reply = String(bytes: buffer[0..<n], encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard reply.hasPrefix("OK") else { throw ClientError.badResponse(reply) }
        return reply
    }

    static func enable() throws { _ = try send("ENABLE") }
    static func disable() throws { _ = try send("DISABLE") }
    static func ping() throws { _ = try send("PING") }

    static func sleepDisabled() throws -> Bool {
        let reply = try send("STATUS")
        // "OK 0" / "OK 1"
        let parts = reply.split(separator: " ")
        if parts.count >= 2, let value = Int(parts[1]) {
            return value != 0
        }
        throw ClientError.badResponse(reply)
    }
}
