import Foundation
import Darwin

/// Menu-bar side of the daemon socket.
enum DaemonClient {
    enum ClientError: Error {
        case notRunning
        case auth(String)
        case refused(String)
    }

    struct Status {
        let protocolVersion: Int
        let sleepDisabled: Bool
        let onAC: Bool
        let daemonVersion: String
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: ServiceConfig.launchDaemonPath)
            && FileManager.default.isExecutableFile(atPath: ServiceConfig.rootExecutablePath)
    }

    static var legacyHelperInstalled: Bool {
        FileManager.default.fileExists(atPath: ServiceConfig.legacyPlist)
            || FileManager.default.fileExists(atPath: ServiceConfig.legacyBinary)
    }

    static func send(_ command: String) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ClientError.notRunning }
        defer { close(fd) }
        UnixSocket.setTimeouts(fd, seconds: 3)
        var addr = UnixSocket.makeAddress(ServiceConfig.socketPath)
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard connected else { throw ClientError.notRunning }
        UnixSocket.writeLine(fd, command)
        guard let reply = UnixSocket.readLine(fd) else { throw ClientError.notRunning }
        if reply.hasPrefix("ERR auth") { throw ClientError.auth(reply) }
        guard reply.hasPrefix("OK") else { throw ClientError.refused(reply) }
        return reply
    }

    static func status() throws -> Status {
        let parts = try send("HELLO").split(separator: " ").map(String.init)
        guard parts.count >= 5, let proto = Int(parts[1]) else {
            throw ClientError.refused(parts.joined(separator: " "))
        }
        return Status(protocolVersion: proto, sleepDisabled: parts[2] == "1",
                      onAC: parts[3] == "1", daemonVersion: parts[4])
    }

    /// Installed, reachable, accepts us, and speaks our protocol.
    static func isUsable() -> Bool {
        guard isInstalled, let s = try? status() else { return false }
        return s.protocolVersion == ServiceConfig.protocolVersion
    }

    static func enable() throws { _ = try send("ENABLE") }
    static func disable() throws { _ = try send("DISABLE") }
}
