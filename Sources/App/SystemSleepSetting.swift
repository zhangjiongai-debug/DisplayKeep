import Foundation
import IOKit
import IOKit.ps

/// Native access to the system "SleepDisabled" power setting (what `pmset disablesleep`
/// toggles) through IOKit's IOPMSetSystemPowerSetting / IOPMCopySystemPowerSettings.
/// These are exported by IOKit but not in the public headers, so they are resolved with dlsym.
enum SystemSleepSetting {
    static let key = "SleepDisabled"

    private typealias SetFn = @convention(c) (CFString, CFTypeRef) -> IOReturn
    private typealias CopyFn = @convention(c) () -> Unmanaged<CFDictionary>?

    private static let handle: UnsafeMutableRawPointer? =
        dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)

    private static let setFn: SetFn? = {
        guard let sym = dlsym(handle, "IOPMSetSystemPowerSetting") else { return nil }
        return unsafeBitCast(sym, to: SetFn.self)
    }()

    private static let copyFn: CopyFn? = {
        guard let sym = dlsym(handle, "IOPMCopySystemPowerSettings") else { return nil }
        return unsafeBitCast(sym, to: CopyFn.self)
    }()

    static var symbolsAvailable: Bool { setFn != nil && copyFn != nil }

    /// Current value; a missing key means sleep is allowed.
    static func isSleepDisabled() -> Bool? {
        guard let copyFn else { return nil }
        guard let dict = copyFn()?.takeRetainedValue() as NSDictionary? else { return false }
        if let value = dict[key] as? Bool { return value }
        if let value = dict[key] as? NSNumber { return value.boolValue }
        return false
    }

    /// Requires root. Returns the IOReturn code (kIOReturnSuccess == 0).
    @discardableResult
    static func setSleepDisabled(_ disabled: Bool) -> IOReturn {
        guard let setFn else { return kIOReturnUnsupported }
        let value: CFBoolean = disabled ? kCFBooleanTrue : kCFBooleanFalse
        return setFn(key as CFString, value)
    }
}

enum PowerSource {
    static func isOnAC() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        else { return false }
        return type == kIOPMACPowerKey
    }
}
