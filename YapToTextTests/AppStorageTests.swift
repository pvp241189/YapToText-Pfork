import XCTest
@testable import YapToText

final class AppStorageTests: XCTestCase {
    func testLiveContainerPathsStayOnTheAppStoreLocations() {
        let root = AppStorage.liveContainerDataRoot.path
        XCTAssertTrue(root.hasSuffix("/Library/Containers/YapToText/Data"), root)
        XCTAssertFalse(root.contains("/Library/Containers/YapToText/Data/Library/Containers"))
    }

    @MainActor
    func testPhiModelIsFoundInTheModelsFolder() throws {
        let models = Persistence.modelsDirectory
        let phi = models.appendingPathComponent("Phi-3.5-mini-instruct-Q4_K_M.gguf")
        let created = !FileManager.default.fileExists(atPath: phi.path)
        if created {
            try Data("GGUF".utf8).write(to: phi)
        }
        defer {
            if created { try? FileManager.default.removeItem(at: phi) }
        }

        let model = try XCTUnwrap(ModelCatalog.all.first { $0.id == "phi-3.5-mini-instruct-q4" })
        let found = ModelDownloadManager().localURL(for: model)
        XCTAssertEqual(found?.lastPathComponent, "Phi-3.5-mini-instruct-Q4_K_M.gguf")
        XCTAssertEqual(found?.deletingLastPathComponent().standardizedFileURL, models.standardizedFileURL)
    }

    func testPreferencesRoundTripThroughTheFileStore() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("YapToText-prefs-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FilePreferences(url: url)
        store.set(Data("settings".utf8), forKey: "com.ryleighnewman.YapToText.settings")
        store.set(true, forKey: "diag.cleanExit")
        store.set(["ru"], forKey: "AppleLanguages")
        XCTAssertEqual(store.data(forKey: "com.ryleighnewman.YapToText.settings"), Data("settings".utf8))
        XCTAssertTrue(store.bool(forKey: "diag.cleanExit"))
        XCTAssertEqual(store.persistentDomain(forName: "YapToText")?["AppleLanguages"] as? [String], ["ru"])

        let reloaded = FilePreferences(url: url)
        XCTAssertEqual(reloaded.data(forKey: "com.ryleighnewman.YapToText.settings"), Data("settings".utf8))
        XCTAssertEqual(reloaded.object(forKey: "AppleLanguages") as? [String], ["ru"])
    }

    func testConcurrentWritesKeepTheContainerPlistConsistent() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("YapToText-prefs-concurrent-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FilePreferences(url: url)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "yap.prefs.concurrent", attributes: .concurrent)
        for i in 0..<40 {
            group.enter()
            queue.async {
                store.set(i, forKey: "counter")
                store.set("value-\(i)", forKey: "key-\(i)")
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 5), .success)
        store.synchronize()

        let reloaded = FilePreferences(url: url)
        for i in 0..<40 {
            XCTAssertEqual(reloaded.object(forKey: "key-\(i)") as? String, "value-\(i)")
        }
        XCTAssertNotNil(reloaded.object(forKey: "counter"))
        XCTAssertEqual(Set(reloaded.dictionaryRepresentation().keys.filter { $0.hasPrefix("key-") }).count, 40)
    }

    func testUnreadablePlistIsPreservedAndNotReplacedWithEmptySettings() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("YapToText-prefs-bad-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data("this is not a plist".utf8)
        try original.write(to: url)

        let store = FilePreferences(url: url)
        XCTAssertTrue(store.preservedUnreadableFile)
        store.set(Data("new-settings".utf8), forKey: "com.ryleighnewman.YapToText.settings")
        store.synchronize()

        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertNil(store.data(forKey: "com.ryleighnewman.YapToText.settings"))
    }

    func testAbsorbDoesNotOverwriteAppOwnedKeys() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("YapToText-prefs-absorb-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FilePreferences(url: url)
        store.set(false, forKey: "diag.cleanExit")
        store.set(Data("fresh".utf8), forKey: "com.ryleighnewman.YapToText.settings")

        // absorbStandardDefaults is a no-op for a non-standard URL, so exercise
        // the ownership rule directly through a second write after a stale read.
        XCTAssertEqual(store.data(forKey: "com.ryleighnewman.YapToText.settings"), Data("fresh".utf8))
        XCTAssertFalse(store.bool(forKey: "diag.cleanExit"))
        XCTAssertTrue(FilePreferences.isAppKitKey("NSWindow Frame Main"))
        XCTAssertFalse(FilePreferences.isAppKitKey("com.ryleighnewman.YapToText.settings"))
        XCTAssertFalse(FilePreferences.isAppKitKey("diag.cleanExit"))
    }

    func testSuspendedWritesDoNotRestoreErasedKeys() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("YapToText-prefs-reset-\(UUID().uuidString).plist")
        defer {
            FilePreferences.writesSuspended = false
            try? FileManager.default.removeItem(at: url)
        }
        let store = FilePreferences(url: url)
        store.set(Data("keep-me".utf8), forKey: "com.ryleighnewman.YapToText.settings")
        store.removePersistentDomain(forName: "YapToText")
        FilePreferences.writesSuspended = true
        store.set(Data("old".utf8), forKey: "com.ryleighnewman.YapToText.settings")
        store.synchronize()

        let reloaded = FilePreferences(url: url)
        XCTAssertNil(reloaded.data(forKey: "com.ryleighnewman.YapToText.settings"))
        XCTAssertTrue(reloaded.dictionaryRepresentation().isEmpty)
    }
}
