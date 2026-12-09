import Foundation

enum PanePreferences {
    static let domain = "com.yost.pane"
    static let defaults = makeDefaults(bundleIdentifier: Bundle.main.bundleIdentifier)
    static func makeDefaults(bundleIdentifier: String?, standard: UserDefaults = .standard) -> UserDefaults {
        // NSUserDefaults rejects a suite equal to the running app's bundle ID.
        // Packaged apps already use that domain through .standard.
        if bundleIdentifier == domain { return standard }
        return UserDefaults(suiteName: domain) ?? standard
    }
    // Explicit import allowlist. No writes to Mac Optimizer's preference domain.
    static let importKeys = ["split.templates", "split.customPct", "split.custom", "split.customRows", "split.layout.v2", "split.gap", "work.layouts.v1", "split.appZones.v1"]

    static func imported(_ source: [String: Any]) -> [String: Any] {
        source.filter { importKeys.contains($0.key) }
    }

    @discardableResult static func importOptimizer(into target: UserDefaults = defaults) -> Int {
        let source = UserDefaults.standard.persistentDomain(forName: "com.yost.macoptimizer") ?? [:]
        let values = imported(source)
        for (key, value) in values { target.set(value, forKey: key) }
        return values.count
    }
}
