import Foundation

enum ProfileRepository {
    static let appGroupIdentifier = "group.com.hinoshiba.daysyet"
    private static let profileKey = "user-profile-v1"

    /// Gallery previews use sample values without opening the shared store.
    /// An installed widget is read-only and can fall back during recovery.
    static func loadForWidget(
        isPreview: Bool,
        readProfile: () -> UserProfile? = { read() }
    ) -> UserProfile {
        if isPreview { return .initial }
        return readProfile() ?? .initial
    }

    /// Only a missing key is a fresh install. Keep an unreadable value intact
    /// until the user retries or confirms deletion in the app.
    static func read(from store: UserDefaults? = defaults) -> UserProfile? {
        guard let store else { return nil }
        guard let value = store.object(forKey: profileKey) else { return .initial }
        guard let data = value as? Data else { return nil }
        return try? decoder.decode(UserProfile.self, from: data)
    }

    static func save(_ profile: UserProfile, to store: UserDefaults? = defaults) -> Bool {
        guard let store, let data = try? encoder.encode(profile) else { return false }
        store.set(data, forKey: profileKey)
        return true
    }

    static func reset(onlyIfUnreadable: Bool, in store: UserDefaults? = defaults) -> Bool {
        guard let store else { return false }
        // The suite may have become available after the recovery screen's
        // last retry. Check the exact store that would be cleared.
        if onlyIfUnreadable, read(from: store) != nil { return false }
        store.removeObject(forKey: profileKey)
        return true
    }

    // The standalone Mac app has no extension or cross-device storage.
#if os(macOS)
    private static let defaults = UserDefaults.standard
#else
    // Retain the usual fast path, but let Try Again reopen a suite that was
    // unavailable at first use. Never substitute the app's private defaults.
    private static let sharedDefaults = UserDefaults(suiteName: appGroupIdentifier)
    private static var defaults: UserDefaults? {
        sharedDefaults ?? UserDefaults(suiteName: appGroupIdentifier)
    }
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
