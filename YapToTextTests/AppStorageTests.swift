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
}
