import Foundation
import Security
import OverlayCore

enum AppearancePreference: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "Match macOS"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Where active trucks are shown.
enum TruckDisplay: String, Codable, CaseIterable, Identifiable {
    case window, menuBar, both
    var id: String { rawValue }
    var label: String {
        switch self {
        case .window: return "Floating window"
        case .menuBar: return "Menu bar"
        case .both: return "Both"
        }
    }
    var usesMenuBar: Bool { self != .window }
    var usesWindow: Bool { self != .menuBar }
}

struct AppSettings: Codable, Equatable {
    var thresholdMinutes = 5
    var stoppedThresholdMinutes = 10
    var postIdleDisplayMinutes = 2
    var exemptPlaceNames = StopPlaceRules.defaultExemptPlaceNames
    var appearance = AppearancePreference.system
    var idleAlertsEnabled = true
    var stopAlertsEnabled = true
    var alertSound = true
    var showOverlayAutomatically = true
    /// How opaque the overlay window is, from 30% (mostly see-through) to 100%.
    var overlayOpacity = 1.0
    var truckDisplay = TruckDisplay.window
    /// Colours by time: from each rule's minutes on, a truck shows in its colour. Empty keeps amber / blue.
    var idleColorRules: [ColorRule] = []
    var stopColorRules: [ColorRule] = []

    static let thresholdRange = 1...240
    static let stoppedThresholdRange = 1...240
    static let postIdleRange = 1...60
    static let opacityRange = 0.3...1.0

    init() {}

    // Tolerates missing keys so new settings can be added later.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        thresholdMinutes = try c.decodeIfPresent(Int.self, forKey: .thresholdMinutes) ?? d.thresholdMinutes
        stoppedThresholdMinutes = try c.decodeIfPresent(Int.self, forKey: .stoppedThresholdMinutes) ?? d.stoppedThresholdMinutes
        postIdleDisplayMinutes = try c.decodeIfPresent(Int.self, forKey: .postIdleDisplayMinutes) ?? d.postIdleDisplayMinutes
        exemptPlaceNames = try c.decodeIfPresent([String].self, forKey: .exemptPlaceNames) ?? d.exemptPlaceNames
        appearance = try c.decodeIfPresent(AppearancePreference.self, forKey: .appearance) ?? d.appearance
        idleAlertsEnabled = try c.decodeIfPresent(Bool.self, forKey: .idleAlertsEnabled) ?? d.idleAlertsEnabled
        stopAlertsEnabled = try c.decodeIfPresent(Bool.self, forKey: .stopAlertsEnabled) ?? d.stopAlertsEnabled
        alertSound = try c.decodeIfPresent(Bool.self, forKey: .alertSound) ?? d.alertSound
        showOverlayAutomatically = try c.decodeIfPresent(Bool.self, forKey: .showOverlayAutomatically) ?? d.showOverlayAutomatically
        overlayOpacity = try c.decodeIfPresent(Double.self, forKey: .overlayOpacity) ?? d.overlayOpacity
        truckDisplay = try c.decodeIfPresent(TruckDisplay.self, forKey: .truckDisplay) ?? d.truckDisplay
        idleColorRules = try c.decodeIfPresent([ColorRule].self, forKey: .idleColorRules) ?? d.idleColorRules
        stopColorRules = try c.decodeIfPresent([ColorRule].self, forKey: .stopColorRules) ?? d.stopColorRules
    }

    func clamped() -> AppSettings {
        var s = self
        s.thresholdMinutes = min(max(s.thresholdMinutes, Self.thresholdRange.lowerBound), Self.thresholdRange.upperBound)
        s.stoppedThresholdMinutes = min(max(s.stoppedThresholdMinutes, Self.stoppedThresholdRange.lowerBound), Self.stoppedThresholdRange.upperBound)
        s.postIdleDisplayMinutes = min(max(s.postIdleDisplayMinutes, Self.postIdleRange.lowerBound), Self.postIdleRange.upperBound)
        s.idleColorRules = s.idleColorRules.cleaned()
        s.stopColorRules = s.stopColorRules.cleaned()
        s.overlayOpacity = min(max(s.overlayOpacity, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
        s.exemptPlaceNames = s.exemptPlaceNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return s
    }

    private static let key = "settings.v1"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s.clamped()
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// Stores the Samsara API token in the login Keychain.
enum TokenStore {
    private static let service = "SamsaraIdleOverlay"
    private static let account = "samsara-api-token"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let token = String(data: data, encoding: .utf8),
              !token.isEmpty else { return nil }
        return token
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

enum AppPaths {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("SamsaraIdleOverlay", isDirectory: true)
    }
}
