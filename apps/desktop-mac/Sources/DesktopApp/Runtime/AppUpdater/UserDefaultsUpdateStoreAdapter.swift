import Foundation

final class UserDefaultsUpdateStoreAdapter: UpdateStoreAdapter, @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(defaults: UserDefaults = .standard, suiteName: String? = nil) {
        self.defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? defaults
        self.prefix = "com.skillflow.desktop.update."
    }

    var lastCheckedAt: Date? {
        get { defaults.object(forKey: prefix + "lastCheckedAt") as? Date }
        set { defaults.set(newValue, forKey: prefix + "lastCheckedAt") }
    }

    var pendingUpdate: PendingUpdate? {
        get {
            guard let data = defaults.data(forKey: prefix + "pendingUpdate") else { return nil }
            return try? decoder.decode(PendingUpdate.self, from: data)
        }
        set {
            if let newValue, let data = try? encoder.encode(newValue) {
                defaults.set(data, forKey: prefix + "pendingUpdate")
            } else {
                defaults.removeObject(forKey: prefix + "pendingUpdate")
            }
        }
    }

    var quietUntil: Date? {
        get { defaults.object(forKey: prefix + "quietUntil") as? Date }
        set { defaults.set(newValue, forKey: prefix + "quietUntil") }
    }

    var preferences: UpdatePreferences {
        get {
            guard let data = defaults.data(forKey: prefix + "preferences"),
                  let value = try? decoder.decode(UpdatePreferences.self, from: data) else {
                return .init()
            }
            return value
        }
        set {
            guard let data = try? encoder.encode(newValue) else { return }
            defaults.set(data, forKey: prefix + "preferences")
        }
    }
}
