import AppKit
import Foundation
import IOKit.ps
import os

/// Manages the user preference and live effect of「合盖保持唤醒」.
///
/// Desired state is remembered in UserDefaults. The actual `pmset disablesleep 1`
/// is applied only when all of the following hold:
///   - desired == true
///   - DisplayKeep's normal keep-awake is active
///   - Mac is on AC power
///   - privileged helper is installed and reachable
///
/// Unplugging AC, pausing keep-awake, quitting, or a helper watchdog timeout
/// all clear SleepDisabled.
final class ClamshellKeepAwakeController {
    static let defaultsKey = "clamshellKeepAwakeDesired"

    private let log = Logger(subsystem: "com.displaykeep.app", category: "clamshell")
    private var powerSourceLoop: CFRunLoopSource?
    private var heartbeatTimer: Timer?
    private var keepAwakeActiveProvider: () -> Bool = { true }

    /// User-facing preference (checkbox). Survives relaunches.
    private(set) var isDesired: Bool {
        didSet { UserDefaults.standard.set(isDesired, forKey: Self.defaultsKey) }
    }

    /// True when SleepDisabled is currently held through the helper.
    private(set) var isEffectivelyEnabled = false

    enum DisplayState {
        case off
        case on
        case suspendedOnBattery
        case suspendedKeepAwakePaused
        case helperMissing
    }

    init() {
        self.isDesired = UserDefaults.standard.bool(forKey: Self.defaultsKey)
    }

    func attach(keepAwakeActive: @escaping () -> Bool) {
        keepAwakeActiveProvider = keepAwakeActive
        startPowerSourceMonitor()
        reconcile(installIfNeeded: false)
    }

    deinit {
        stopHeartbeat()
        if let powerSourceLoop {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSourceLoop, .commonModes)
        }
    }

    var displayState: DisplayState {
        if !isDesired { return .off }
        if !keepAwakeActiveProvider() { return .suspendedKeepAwakePaused }
        if !isOnACPower() { return .suspendedOnBattery }
        if !HelperClient.isInstalled { return .helperMissing }
        return isEffectivelyEnabled ? .on : .helperMissing
    }

    /// Menu checkbox reflects the remembered preference.
    var menuState: NSControl.StateValue {
        isDesired ? .on : .off
    }

    var menuTitle: String {
        switch displayState {
        case .off, .on:
            return "合盖保持唤醒"
        case .suspendedOnBattery:
            return "合盖保持唤醒（已暂停：使用电池）"
        case .suspendedKeepAwakePaused:
            return "合盖保持唤醒（已暂停：保持唤醒已关）"
        case .helperMissing:
            return "合盖保持唤醒（需安装辅助程序）"
        }
    }

    /// Toggle the preference from the menu. May prompt for admin on first enable.
    func toggleDesired() {
        if isDesired {
            isDesired = false
            reconcile(installIfNeeded: false)
            return
        }
        isDesired = true
        reconcile(installIfNeeded: true)
    }

    /// Call when keep-awake starts or stops.
    func keepAwakeActivityChanged() {
        reconcile(installIfNeeded: false)
    }

    /// Always clear SleepDisabled (quit / terminate path). Preference is unchanged.
    func forceDisableEffect() {
        applyEffect(false)
        stopHeartbeat()
    }

    // MARK: - Reconcile

    func reconcile(installIfNeeded: Bool) {
        let wantEffect = isDesired && keepAwakeActiveProvider() && isOnACPower()
        if wantEffect {
            if HelperInstaller.needsInstall() {
                if installIfNeeded {
                    let ok = HelperInstaller.installInteractive()
                    if !ok {
                        applyEffect(false)
                        stopHeartbeat()
                        return
                    }
                } else {
                    applyEffect(false)
                    stopHeartbeat()
                    return
                }
            }
            applyEffect(true)
            startHeartbeat()
        } else {
            applyEffect(false)
            stopHeartbeat()
        }
    }

    private func applyEffect(_ enable: Bool) {
        guard HelperClient.isInstalled else {
            isEffectivelyEnabled = false
            return
        }
        do {
            if enable {
                try HelperClient.enable()
                isEffectivelyEnabled = true
                log.info("clamshell effect enabled")
            } else {
                try HelperClient.disable()
                isEffectivelyEnabled = false
                log.info("clamshell effect disabled")
            }
        } catch {
            isEffectivelyEnabled = false
            log.error("helper command failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Power source

    func isOnACPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return false
        }
        if let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? {
            return type == kIOPMACPowerKey
        }
        return false
    }

    private func startPowerSourceMonitor() {
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let uncontrolled = Unmanaged<ClamshellKeepAwakeController>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                uncontrolled.reconcile(installIfNeeded: false)
            }
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let loop = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else {
            log.error("failed to create power-source run-loop source")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), loop, .commonModes)
        powerSourceLoop = loop
    }

    // MARK: - Heartbeat

    private func startHeartbeat() {
        stopHeartbeat()
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            self?.heartbeat()
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
        heartbeat()
    }

    private func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    private func heartbeat() {
        guard isDesired, keepAwakeActiveProvider(), isOnACPower() else { return }
        do {
            try HelperClient.ping()
            if let disabled = try? HelperClient.sleepDisabled(), !disabled {
                try HelperClient.enable()
                isEffectivelyEnabled = true
            }
        } catch {
            log.error("heartbeat failed: \(String(describing: error), privacy: .public)")
            isEffectivelyEnabled = false
        }
    }
}
