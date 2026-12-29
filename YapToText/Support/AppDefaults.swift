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
/// test root. The container file is the source of truth. cfprefsd ignores a
/// redirected home directory, so this writes the plist file directly.
final class FilePreferences: DefaultsStoring {
    static let standard = FilePreferences(url: AppStorage.preferencesURL)

    /// After Erase All Data, ignore later writes so teardown cannot restore
    /// the wiped keys.
    nonisolated(unsafe) static var writesSuspended = false

    private let url: URL
    private let lock = NSLock()
    private var values: [String: Any]
    /// Keys this store has written or loaded. Absorb must not replace them
    /// with a stale UserDefaults.standard value.
    private var ownedKeys: Set<String>
    /// True when the on-disk plist exists but could not be read or parsed.
    /// Writes stay disabled so the original file is preserved.
    private(set) var preservedUnreadableFile = false
    private var mirrorsStandardDefaults: Bool {
        url.standardizedFileURL == AppStorage.preferencesURL.standardizedFileURL
            && !AppStorage.isIsolatedLaunch
    }

    init(url: URL) {
        self.url = url
        switch Self.load(url) {
        case .missing:
            self.values = [:]
            self.ownedKeys = []
        case .loaded(let dict):
            self.values = dict
            self.ownedKeys = Set(dict.keys)
        case .unreadable:
            self.values = [:]
            self.ownedKeys = []
            self.preservedUnreadableFile = true
        }
    }

    func object(forKey defaultName: String) -> Any? {
        lock.lock(); defer { lock.unlock() }
        return values[defaultName]
    }

    func set(_ value: Any?, forKey defaultName: String) {
        lock.lock()
        guard canWriteLocked() else {
            lock.unlock()
            return
        }
        if let value {
            values[defaultName] = value
        } else {
            values.removeValue(forKey: defaultName)
        }
        ownedKeys.insert(defaultName)
        persistLocked()
        let shouldMirror = mirrorsStandardDefaults
        lock.unlock()
        // Mirror after unlocking so a defaults-change callback cannot deadlock
        // on this store. Persistence itself stays serialized by the lock.
        if shouldMirror {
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
        // Reset is allowed to replace even an unreadable file: the user asked
        // to erase the domain. Keep the unreadable original beside it first.
        if preservedUnreadableFile {
            Self.preserveUnreadableCopy(of: url)
            preservedUnreadableFile = false
        }
        values = [:]
        ownedKeys = []
        persistLocked(force: true)
        let shouldMirror = mirrorsStandardDefaults
        lock.unlock()
        if shouldMirror, let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
    }

    @discardableResult
    func synchronize() -> Bool {
        lock.lock()
        guard canWriteLocked() else {
            lock.unlock()
            return false
        }
        persistLocked()
        let shouldMirror = mirrorsStandardDefaults
        lock.unlock()
        if shouldMirror {
            UserDefaults.standard.synchronize()
        }
        return true
    }

    /// Pull only AppKit-owned keys from the process defaults. App keys stay
    /// whatever the container plist last stored.
    func absorbStandardDefaults() {
        guard mirrorsStandardDefaults,
              let id = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: id) else { return }
        lock.lock()
        defer { lock.unlock() }
        guard canWriteLocked() else { return }
        var changed = false
        for (key, value) in domain where Self.isAppKitKey(key) {
            if !Self.plistEqual(values[key], value) {
                values[key] = value
                changed = true
            }
        }
        if changed {
            persistLocked()
        }
    }

    private func canWriteLocked() -> Bool {
        if Self.writesSuspended { return false }
        if preservedUnreadableFile { return false }
        return true
    }

    private func persistLocked(force: Bool = false) {
        if !force && !canWriteLocked() { return }
        Self.save(values, to: url)
    }

    static func isAppKitKey(_ key: String) -> Bool {
        key.hasPrefix("NS") || key.hasPrefix("com.apple.")
    }

    private static func plistEqual(_ lhs: Any?, _ rhs: Any) -> Bool {
        guard let lhs else { return false }
        return (lhs as AnyObject).isEqual(rhs)
    }

    private enum LoadResult {
        case missing
        case loaded([String: Any])
        case unreadable
    }

    private static func load(_ url: URL) -> LoadResult {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = object as? [String: Any] else {
            return .unreadable
        }
        return .loaded(dict)
    }

    private static func preserveUnreadableCopy(of url: URL) {
        let backup = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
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

    private static var syncObserver: NSObjectProtocol?

    /// AppKit writes window frames and similar keys to UserDefaults.standard.
    /// Mirror only those AppKit keys back into the container plist. Isolated
    /// launches never touch the real home preferences domain.
    static func startSyncingAppKitPreferences() {
        guard !AppStorage.isIsolatedLaunch else { return }
        guard syncObserver == nil else { return }
        syncObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: nil
        ) { _ in
            FilePreferences.standard.absorbStandardDefaults()
        }
    }

    static func stopSyncingAppKitPreferences() {
        if let syncObserver {
            NotificationCenter.default.removeObserver(syncObserver)
            self.syncObserver = nil
        }
    }
}
