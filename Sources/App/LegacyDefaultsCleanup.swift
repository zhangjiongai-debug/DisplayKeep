import Foundation
import os

/// Removes leftover preferences from the removed 1.0.1–1.0.3 balance feature
/// (keys prefixed "balance."). Safe to run on every launch: it only deletes
/// keys that exist. API keys were stored in the keychain, not here, and are not touched.
enum LegacyDefaultsCleanup {
    static func removeBalanceKeys() {
        let defaults = UserDefaults.standard
        let legacy = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("balance.") }
        guard !legacy.isEmpty else { return }
        for key in legacy {
            defaults.removeObject(forKey: key)
        }
        Logger(subsystem: "com.displaykeep.app", category: "defaults")
            .info("Removed \(legacy.count) legacy balance preference(s)")
    }
}
