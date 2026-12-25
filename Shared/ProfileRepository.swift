import Foundation

enum ProfileRepository {
    static let appGroupIdentifier = "group.com.hinoshiba.daysyet"
    private static let profileKey = "user-profile-v1"

    /// A widget is read-only and may use placeholders while the app offers recovery.
    static func load() -> UserProfile {
        read() ?? .initial
    }

    /// Only a missing key is a fresh install. Keep an unreadable value intact
    /// until the user retries or confirms deletion in the app.
    static func read(from store: UserDefaults = defaults) -> UserProfile? {
        guard let value = store.object(forKey: profileKey) else { return .initial }
        guard let data = value as? Data else { return nil }
        return try? decoder.decode(UserProfile.self, from: data)
    }

    static func save(_ profile: UserProfile) {
        guard let data = try? encoder.encode(profile) else { return }
        defaults.set(data, forKey: profileKey)
    }

    static func reset() {
        defaults.removeObject(forKey: profileKey)
#if !os(macOS)
        // Retired app-only editor choice predates the shared widget layout.
        UserDefaults.standard.removeObject(forKey: "widget.editor.layout")
#endif
    }

    // The standalone Mac app has no extension or cross-device storage.
#if os(macOS)
    private static let defaults = UserDefaults.standard
#else
    private static let defaults = UserDefaults(suiteName: appGroupIdentifier)!
#endif

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}
