import Foundation

/// Hidden diagnostics entry point used by the build scripts to verify the
/// power assertions without driving the UI:
///
///     DisplayKeep --self-test
///
/// It starts, pauses, resumes and stops the assertions, printing each state so
/// `pmset -g assertions` can be sampled in parallel.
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

        exit(started && resumed ? 0 : 1)
    }
}
