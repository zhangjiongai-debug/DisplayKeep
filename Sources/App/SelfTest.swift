import Foundation

/// Hidden diagnostics entry point used by the build scripts:
///
///     DisplayKeep --self-test
///
/// Starts, pauses, resumes and stops the assertions, then checks (read-only) that
/// the IOKit SleepDisabled symbols resolve. It never changes power settings.
enum SelfTest {
    static func run() {
        func log(_ message: String) {
            print("[self-test] \(message)")
            fflush(stdout)
        }

        let controller = KeepAwakeController()
        log("START requested")
        let started = controller.start()
        log("START ok=\(started) active=\(controller.isActive) assertions=\(controller.assertionCount)")
        Thread.sleep(forTimeInterval: 3)

        controller.stop()
        log("PAUSE active=\(controller.isActive) assertions=\(controller.assertionCount)")
        Thread.sleep(forTimeInterval: 3)

        let resumed = controller.start()
        log("RESUME ok=\(resumed) active=\(controller.isActive) assertions=\(controller.assertionCount)")
        Thread.sleep(forTimeInterval: 3)

        controller.stop()
        log("STOP active=\(controller.isActive) assertions=\(controller.assertionCount)")

        let symbols = SystemSleepSetting.symbolsAvailable
        let current = SystemSleepSetting.isSleepDisabled()
        log("IOPM symbols=\(symbols) SleepDisabled=\(current.map { $0 ? "1" : "0" } ?? "unknown") AC=\(PowerSource.isOnAC())")

        exit(started && resumed && symbols ? 0 : 1)
    }
}
