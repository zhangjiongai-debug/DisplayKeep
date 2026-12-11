import Foundation
import Darwin

/// Privileged helper for DisplayKeep.
/// Runs as root via LaunchDaemon. Responsibilities:
///   1. On start (including boot): always `pmset -a disablesleep 0`
///   2. Accept ENABLE / DISABLE / PING / STATUS over a Unix domain socket
///   3. Watchdog: if enabled and no client traffic for `watchdogSeconds`, auto-disable
///
/// Socket: /var/run/com.displaykeep.helper.sock (mode 0666; protocol is intentionally narrow)

let socketPath = "/var/run/com.displaykeep.helper.sock"
let watchdogSeconds: TimeInterval = 45
let label = "com.displaykeep.app.helper"

func log(_ message: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("[\(ts)] \(label): \(message)\n".utf8))
}

@discardableResult
func runPmsetDisableSleep(_ enabled: Bool) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    process.arguments = ["-a", "disablesleep", enabled ? "1" : "0"]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
        process.waitUntilExit()
        let ok = process.terminationStatus == 0
        if !ok {
            log("pmset disablesleep \(enabled ? 1 : 0) failed status=\(process.terminationStatus)")
        }
        return ok
    } catch {
        log("pmset launch failed: \(error)")
        return false
    }
}

final class HelperState: @unchecked Sendable {
    private let lock = NSLock()
    private var sleepDisabled = false
    private var lastClientActivity = Date()

    func noteActivity() {
        lock.lock()
        lastClientActivity = Date()
        lock.unlock()
    }

    func setSleepDisabled(_ value: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        lastClientActivity = Date()
        if sleepDisabled == value {
            return true
        }
        let ok = runPmsetDisableSleep(value)
        if ok {
            sleepDisabled = value
            log(value ? "disablesleep=1" : "disablesleep=0")
        }
        return ok
    }

    func status() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return sleepDisabled
    }

    func watchdogTick() {
        lock.lock()
        let enabled = sleepDisabled
        let idle = Date().timeIntervalSince(lastClientActivity)
        lock.unlock()
        if enabled && idle >= watchdogSeconds {
            log("watchdog: no client for \(Int(idle))s — forcing disablesleep=0")
            _ = setSleepDisabled(false)
        }
    }
}

let state = HelperState()

// Boot / (re)start safety: never leave SleepDisabled stuck on.
_ = runPmsetDisableSleep(false)
_ = state.setSleepDisabled(false) // sync internal flag; pmset already 0
log("started; SleepDisabled reset to 0")

unlink(socketPath)

let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else {
    log("socket() failed errno=\(errno)")
    exit(1)
}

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

let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
let bindOK: Bool = withUnsafePointer(to: &addr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        bind(fd, sockPtr, addrLen) == 0
    }
}
guard bindOK else {
    log("bind(\(socketPath)) failed errno=\(errno)")
    exit(1)
}

chmod(socketPath, 0o666)
guard listen(fd, 8) == 0 else {
    log("listen() failed errno=\(errno)")
    exit(1)
}

let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
source.setEventHandler {
    let client = accept(fd, nil, nil)
    guard client >= 0 else { return }
    DispatchQueue.global(qos: .userInitiated).async {
        handleClient(client)
    }
}
source.setCancelHandler {
    close(fd)
    unlink(socketPath)
}
source.resume()

let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
watchdog.schedule(deadline: .now() + 10, repeating: 10)
watchdog.setEventHandler {
    state.watchdogTick()
}
watchdog.resume()

signal(SIGTERM) { _ in
    _ = runPmsetDisableSleep(false)
    unlink(socketPath)
    exit(0)
}
signal(SIGINT) { _ in
    _ = runPmsetDisableSleep(false)
    unlink(socketPath)
    exit(0)
}

@Sendable func reply(_ client: Int32, _ text: String) {
    let data = Data((text + "\n").utf8)
    data.withUnsafeBytes { raw in
        if let base = raw.bindMemory(to: UInt8.self).baseAddress {
            _ = write(client, base, data.count)
        }
    }
}

func handleClient(_ client: Int32) {
    defer { close(client) }
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 256)
    while true {
        let n = read(client, &chunk, chunk.count)
        if n <= 0 { break }
        buffer.append(contentsOf: chunk[0..<n])
        while let range = buffer.range(of: Data("\n".utf8)) {
            let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            let line = String(data: lineData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased() ?? ""
            guard !line.isEmpty else { continue }
            state.noteActivity()
            switch line {
            case "ENABLE":
                reply(client, state.setSleepDisabled(true) ? "OK" : "ERR pmset failed")
            case "DISABLE":
                reply(client, state.setSleepDisabled(false) ? "OK" : "ERR pmset failed")
            case "PING":
                reply(client, "OK")
            case "STATUS":
                reply(client, "OK \(state.status() ? 1 : 0)")
            default:
                reply(client, "ERR unknown command")
            }
        }
    }
}

log("listening on \(socketPath)")
dispatchMain()
