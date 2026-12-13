import Foundation

/// A one-use diagnostic nonce. No typed text, clipboard, network or permission overrides.
nonisolated enum HexConnectionProbe {
    static let responder = "hexHU.connection.responder"
    static let container = "hexHU.connection.container"
    private static let request = "hexHU.connection.request"
    private static let response = "hexHU.connection.response"

    static func start(in store: UserDefaults) -> String {
        let id = UUID().uuidString
        store.set(id, forKey: request)
        return id
    }

    static func answer(in store: UserDefaults?) {
        guard let id = store?.string(forKey: request), UUID(uuidString: id) != nil,
              store?.string(forKey: response) != id else { return }
        store?.set(Bundle.main.bundleIdentifier ?? "Unknown", forKey: responder)
        let group = HexInstallation.group(for: Bundle.main.bundleIdentifier)
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil
        store?.set(shared, forKey: container)
        store?.set(id, forKey: response)
    }

    static func received(_ id: String, in store: UserDefaults) -> Bool {
        store.string(forKey: response) == id
    }
}

nonisolated enum HexInstallation {
    // isideload 0.5.2 assigns group.<appID> to both targets. Resolve even before
    // Full Access is granted: a temporarily unavailable container must not change suites.
    static func group(for bundleID: String?) -> String {
        let base = "anomaly.hex.mobile"
        let original = "group." + base
        guard var id = bundleID else { return original }
        if id.hasSuffix(".keyboard") { id.removeLast(".keyboard".count) }
        guard id.hasPrefix(base + ".") else { return original }
        let team = id.dropFirst(base.count + 1).utf8
        guard team.count == 10, team.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else {
            return original
        }
        return "group." + id
    }
}
