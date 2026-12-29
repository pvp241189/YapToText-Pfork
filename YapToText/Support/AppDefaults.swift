import Foundation

/// UserDefaults methods the app actually uses. File-backed storage and the
/// system UserDefaults suite both satisfy this so restore-scratch can stay
/// on a temporary suite.
protocol DefaultsStoring: AnyObject {
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
    func data(forKey defaultName: String) -> Data?
    func bool(forKey defaultName: String) -> Bool
    func integer(forKey defaultName: String) -> Int
    func double(forKey defaultName: String) -> Double
    func dictionaryRepresentation() -> [String: Any]
    func persistentDomain(forName domainName: String) -> [String: Any]?
    func removePersistentDomain(forName domainName: String)
    @discardableResult func synchronize() -> Bool
}

extension UserDefaults: DefaultsStoring {}

/// Preferences stored in the App Store container plist, or in the isolated
/// test root. cfprefsd ignores a redirected home directory, so this writes
/// the plist file directly.
final class FilePreferences: DefaultsStoring {
    static let standard = FilePreferences(url: AppStorage.preferencesURL)

    private let url: URL
    private let lock = NSLock()
    private var values: [String: Any]
    private var mirrorsStandardDefaults: Bool {
        url.standardizedFileURL == AppStorage.preferencesURL.standardizedFileURL
    }

    init(url: URL) {
        self.url = url
        self.values = Self.load(url)
    }

    func object(forKey defaultName: String) -> Any? {
        lock.lock(); defer { lock.unlock() }
        return values[defaultName]
    }

    func set(_ value: Any?, forKey defaultName: String) {
        lock.lock()
        if let value {
            values[defaultName] = value
        } else {
            values.removeValue(forKey: defaultName)
        }
        let snapshot = values
        lock.unlock()
        Self.save(snapshot, to: url)
        // Keep AppKit / localization reads of UserDefaults.standard aligned with
        // the container plist this store owns.
        if mirrorsStandardDefaults {
            if let value {
                UserDefaults.standard.set(value, forKey: defaultName)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultName)
            }
        }
    }

    func removeObject(forKey defaultName: String) {
        set(nil, forKey: defaultName)
    }

    func data(forKey defaultName: String) -> Data? {
        object(forKey: defaultName) as? Data
    }

    func bool(forKey defaultName: String) -> Bool {
        switch object(forKey: defaultName) {
        case let value as Bool: return value
        case let value as NSNumber: return value.boolValue
        case let value as String: return (value as NSString).boolValue
        default: return false
        }
    }

    func integer(forKey defaultName: String) -> Int {
        switch object(forKey: defaultName) {
        case let value as Int: return value
        case let value as NSNumber: return value.intValue
        case let value as String: return Int(value) ?? 0
        default: return 0
        }
    }

    func double(forKey defaultName: String) -> Double {
        switch object(forKey: defaultName) {
        case let value as Double: return value
        case let value as NSNumber: return value.doubleValue
        case let value as String: return Double(value) ?? 0
        default: return 0
        }
    }

    func dictionaryRepresentation() -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        return values
    }

    func persistentDomain(forName domainName: String) -> [String: Any]? {
        guard domainName == Bundle.main.bundleIdentifier || domainName == "YapToText" else { return nil }
        return dictionaryRepresentation()
    }

    func removePersistentDomain(forName domainName: String) {
        guard domainName == Bundle.main.bundleIdentifier || domainName == "YapToText" else { return }
        lock.lock()
        values = [:]
        lock.unlock()
        Self.save([:], to: url)
        if mirrorsStandardDefaults, let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
    }

    @discardableResult
    func synchronize() -> Bool {
        lock.lock()
        let snapshot = values
        lock.unlock()
        Self.save(snapshot, to: url)
        if mirrorsStandardDefaults {
            UserDefaults.standard.synchronize()
        }
        return true
    }

    /// Pull AppKit keys from the process defaults into the container plist.
    func absorbStandardDefaults() {
        guard let id = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: id) else { return }
        lock.lock()
        var changed = false
        for (key, value) in domain {
            if !Self.plistEqual(values[key], value) {
                values[key] = value
                changed = true
            }
        }
        let snapshot = values
        lock.unlock()
        if changed {
            Self.save(snapshot, to: url)
        }
    }

    private static func plistEqual(_ lhs: Any?, _ rhs: Any) -> Bool {
        guard let lhs else { return false }
        return (lhs as AnyObject).isEqual(rhs)
    }

    private static func load(_ url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = object as? [String: Any] else {
            return [:]
        }
        return dict
    }

    private static func save(_ values: [String: Any], to url: URL) {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0) else {
            return
        }
        try? data.write(to: url, options: [.atomic])
    }
}

enum AppDefaults {
    static var standard: DefaultsStoring { FilePreferences.standard }

    /// AppKit writes window frames and similar keys to UserDefaults.standard.
    /// Mirror those keys back into the container plist so every preference stays
    /// in the same place the App Store build used.
    static func startSyncingAppKitPreferences() {
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: nil
        ) { _ in
            FilePreferences.standard.absorbStandardDefaults()
        }
    }
}
