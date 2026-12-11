import AppKit
import Foundation
import IOKit.ps
import os

/// App-side logic for「合盖保持唤醒」. The effect is held only while:
/// preference on + keep-awake active + AC power + daemon usable. The daemon
/// enforces AC power and the heartbeat watchdog on its own as well.
final class ClamshellKeepAwakeController {
    static let defaultsKey = "clamshellKeepAwakeDesired"

    private let log = Logger(subsystem: "com.displaykeep.app", category: "clamshell")
    private var powerSourceLoop: CFRunLoopSource?
    private var heartbeatTimer: Timer?
    private var keepAwakeActiveProvider: () -> Bool = { true }

    private(set) var isDesired: Bool {
        didSet { UserDefaults.standard.set(isDesired, forKey: Self.defaultsKey) }
    }
    private(set) var isEffectivelyEnabled = false

    enum DisplayState { case off, on, suspendedOnBattery, suspendedKeepAwakePaused, serviceMissing }

    init() {
        isDesired = UserDefaults.standard.bool(forKey: Self.defaultsKey)
    }

    func attach(keepAwakeActive: @escaping () -> Bool) {
        keepAwakeActiveProvider = keepAwakeActive
        startPowerSourceMonitor()
        reconcile(installIfNeeded: false)
    }

    var displayState: DisplayState {
        if !isDesired { return .off }
        if !keepAwakeActiveProvider() { return .suspendedKeepAwakePaused }
        if !PowerSource.isOnAC() { return .suspendedOnBattery }
        // Missing, not running, incompatible protocol, or rejected by the daemon.
        if !DaemonClient.isUsable() { return .serviceMissing }
        return .on
    }

    var menuState: NSControl.StateValue { isDesired ? .on : .off }

    var menuTitle: String {
        // Authorization state is independent of the checkbox.
        if !DaemonClient.isUsable() {
            return serviceInstalled
                ? "合盖保持唤醒（需重新授权，点击授权）"
                : "合盖保持唤醒（未授权，点击授权）"
        }
        switch displayState {
        case .suspendedOnBattery: return "合盖保持唤醒（已暂停：使用电池）"
        case .suspendedKeepAwakePaused: return "合盖保持唤醒（已暂停：保持唤醒已关）"
        default: return "合盖保持唤醒"
        }
    }

    var serviceInstalled: Bool { DaemonClient.isInstalled || DaemonClient.legacyHelperInstalled }

    /// Clicking the menu item.
    ///
    /// While the background service is not authorized (missing / incompatible),
    /// a click only (re)tries authorization and leaves the checkbox unchanged.
    /// Once authorized, the click toggles the preference as usual.
    func menuItemClicked() {
        if !DaemonClient.isUsable() {
            requestAuthorization()
            return
        }
        isDesired.toggle()
        reconcile(installIfNeeded: isDesired)
    }

    /// Called once per launch, shortly after start-up (also after a Sparkle
    /// relaunch or launch at login). Asks for authorization automatically if the
    /// service is missing or incompatible, regardless of the checkbox.
    /// If the user cancels, nothing prompts again until the next launch.
    func promptAuthorizationOnLaunchIfNeeded() {
        guard !DaemonClient.isUsable() else { return }
        requestAuthorization()
    }

    /// Runs the install flow. Installing does not enable anything by itself;
    /// the effect is applied afterwards only when allowed (preference on, AC, keep-awake on).
    private func requestAuthorization() {
        if ServiceInstaller.installInteractive(reinstall: serviceInstalled) {
            reconcile(installIfNeeded: false)
        }
    }

    func keepAwakeActivityChanged() { reconcile(installIfNeeded: false) }

    func forceDisableEffect() {
        stopHeartbeat()
        try? DaemonClient.disable()
        isEffectivelyEnabled = false
    }

    func uninstallService() {
        stopHeartbeat()
        if ServiceInstaller.uninstallInteractive() {
            isDesired = false
            isEffectivelyEnabled = false
        } else {
            reconcile(installIfNeeded: false)
        }
    }

    func reconcile(installIfNeeded: Bool) {
        let want = isDesired && keepAwakeActiveProvider() && PowerSource.isOnAC()
        guard want else {
            stopHeartbeat()
            if DaemonClient.isInstalled { try? DaemonClient.disable() }
            isEffectivelyEnabled = false
            return
        }
        if !DaemonClient.isUsable() {
            // Missing, outdated protocol, legacy 1.0.5 helper, or signature mismatch.
            guard installIfNeeded,
                  ServiceInstaller.installInteractive(reinstall: serviceInstalled)
            else {
                stopHeartbeat()
                isEffectivelyEnabled = false
                return
            }
        }
        applyEnable()
        startHeartbeat()
    }

    private func applyEnable() {
        do {
            try DaemonClient.enable()
            isEffectivelyEnabled = true
        } catch {
            isEffectivelyEnabled = false
            log.error("enable failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func startPowerSourceMonitor() {
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let me = Unmanaged<ClamshellKeepAwakeController>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { me.reconcile(installIfNeeded: false) }
        }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource(callback, ctx)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        powerSourceLoop = src
    }

    private func startHeartbeat() {
        guard heartbeatTimer == nil else { return }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.heartbeat() }
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    private func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    /// Keeps the daemon watchdog fed and re-asserts the setting if the daemon
    /// restored it (e.g. restart) while we still want it.
    private func heartbeat() {
        guard isDesired, keepAwakeActiveProvider(), PowerSource.isOnAC() else {
            reconcile(installIfNeeded: false)
            return
        }
        do {
            let s = try DaemonClient.status()
            if !s.sleepDisabled { try DaemonClient.enable() }
            isEffectivelyEnabled = true
        } catch {
            isEffectivelyEnabled = false
            log.error("heartbeat failed: \(String(describing: error), privacy: .public)")
        }
    }
}
