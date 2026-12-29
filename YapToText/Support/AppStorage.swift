import Foundation

/// Resolves the on-disk home for this local build.
///
/// The App Store copy is sandboxed, so its data lives in
/// `~/Library/Containers/YapToText/Data`. This build is not sandboxed, but it
/// keeps using that same container so existing settings, history, audio, and
/// models stay in place and Hammerspoon scripts keep working.
///
/// Isolated test launches can point storage at another root with
/// `YAPTOTEXT_DATA_ROOT` or `--yap-data-root PATH`. The root uses the same
/// layout as the container `Data` folder.
enum AppStorage {
    static let dataRootEnvironmentKey = "YAPTOTEXT_DATA_ROOT"
    static let dataRootArgument = "--yap-data-root"

    /// Container-style data root (`.../Data`), not the YapToText folder itself.
    static var dataRoot: URL {
        if let override = explicitDataRoot() {
            return override
        }
        if isRunningTests {
            return testDataRoot
        }
        return liveContainerDataRoot
    }

    static var applicationSupportDirectory: URL {
        let dir = dataRoot
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("YapToText", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var preferencesURL: URL {
        let dir = dataRoot
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Preferences", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("YapToText.plist")
    }

    static var logsDirectory: URL {
        let dir = dataRoot
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var liveContainerDataRoot: URL {
        realHomeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Containers", isDirectory: true)
            .appendingPathComponent("YapToText", isDirectory: true)
            .appendingPathComponent("Data", isDirectory: true)
    }

    /// Real account home, even if a process environment redirected NSHomeDirectory.
    static var realHomeDirectory: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// True when this process was pointed at a temporary data root.
    static var isIsolatedLaunch: Bool {
        explicitDataRoot() != nil
    }

    private static let testDataRoot: URL = {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("YapToText-xctest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func explicitDataRoot() -> URL? {
        if let env = ProcessInfo.processInfo.environment[dataRootEnvironmentKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: dataRootArgument), args.indices.contains(index + 1) {
            let path = args[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return nil
    }
}
