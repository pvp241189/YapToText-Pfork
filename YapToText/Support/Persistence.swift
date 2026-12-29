import Foundation

/// Tiny JSON-file store under the YapToText Application Support folder.
/// This local build is not sandboxed, so the folder is pinned to the App Store
/// container path that already holds the user's history, audio, and models:
/// ~/Library/Containers/YapToText/Data/Library/Application Support/YapToText
/// Isolated launches can redirect that root with YAPTOTEXT_DATA_ROOT or
/// --yap-data-root.
enum Persistence {
    /// Tests point this at a temporary folder so they never read or write real user data.
    static var overrideDirectory: URL?

    static var directory: URL {
        let dir: URL
        if let overrideDirectory {
            dir = overrideDirectory
        } else {
            dir = AppStorage.applicationSupportDirectory
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Set by "Erase All Data" once the files are gone, so nothing re-creates them on the
    /// way out (stores flush and history clears during termination).
    nonisolated(unsafe) static var writesSuspended = false

    static func save<T: Encodable>(_ value: T, to name: String) {
        guard !writesSuspended else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(name), options: [.atomic])
    }
}
