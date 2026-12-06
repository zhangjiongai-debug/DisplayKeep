import Foundation
import IOKit.pwr_mgt
import os

/// Owns the IOPM power assertions that are the programmatic equivalent of
/// `caffeinate -i -m -s`:
///
///   -i  PreventUserIdleSystemSleep  (system will not idle-sleep)
///   -m  PreventDiskIdle             (internal disks will not idle-sleep)
///   -s  PreventSystemSleep          (no system sleep while on AC power)
///
/// Display sleep is deliberately *not* prevented, matching `caffeinate -i -m -s`.
final class KeepAwakeController {
    static let reason = "DisplayKeep is keeping the Mac awake"

    private static let assertionTypes: [String] = [
        kIOPMAssertPreventUserIdleSystemSleep as String,
        kIOPMAssertPreventDiskIdle as String,
        kIOPMAssertionTypePreventSystemSleep as String,
    ]

    private let log = Logger(subsystem: "com.displaykeep.app", category: "keep-awake")
    private var assertionIDs: [IOPMAssertionID] = []

    private(set) var isActive = false

    var assertionCount: Int { assertionIDs.count }

    /// Creates the three power assertions. Returns `true` when the app is now
    /// keeping the Mac awake (at least one assertion could be created).
    @discardableResult
    func start() -> Bool {
        guard !isActive else { return true }

        var created: [IOPMAssertionID] = []
        for type in Self.assertionTypes {
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                type as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                Self.reason as CFString,
                &id
            )
            if result == kIOReturnSuccess {
                created.append(id)
                log.info("Created assertion \(type, privacy: .public) id=\(id)")
            } else {
                log.error("Failed to create assertion \(type, privacy: .public) status=\(result)")
            }
        }

        guard !created.isEmpty else {
            log.error("No power assertion could be created")
            return false
        }

        assertionIDs = created
        isActive = true
        log.info("Keeping awake with \(created.count) assertion(s)")
        return true
    }

    /// Releases every assertion. Use `start()` to resume.
    func stop() {
        guard !assertionIDs.isEmpty else {
            isActive = false
            return
        }
        for id in assertionIDs {
            let result = IOPMAssertionRelease(id)
            if result != kIOReturnSuccess {
                log.error("Failed to release assertion id=\(id) status=\(result)")
            }
        }
        assertionIDs.removeAll()
        isActive = false
        log.info("Released all power assertions")
    }

    func toggle() {
        if isActive {
            stop()
        } else {
            start()
        }
    }

    deinit {
        for id in assertionIDs {
            IOPMAssertionRelease(id)
        }
    }
}
