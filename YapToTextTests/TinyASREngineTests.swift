import XCTest
import AVFoundation
@testable import YapToText

/// End-to-end TinyASR pass through the same engine the app uses. Skips when the bundled
/// models are not present so a checkout without the fetched files still tests cleanly.
final class TinyASREngineTests: XCTestCase {
    func testTranscribesBundledRussianSampleIfPresent() async throws {
        try XCTSkipUnless(TinyASREngine.modelsAvailable(), "TinyASR models not bundled")
        guard let sample = Bundle(for: TinyASREngineTests.self).url(forResource: "tinyasr-ru", withExtension: "wav")
                ?? bundledSample() else {
            throw XCTSkip("Russian sample audio not installed")
        }

        let engine = TinyASREngine()
        let available = await engine.isAvailable()
        XCTAssertTrue(available)
        try await engine.beginSession(localeIdentifier: "ru-RU") { _ in }

        let file = try AVAudioFile(forReading: sample)
        let chunk = AVAudioFrameCount(4096)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { break }
            try file.read(into: buffer, frameCount: chunk)
            if buffer.frameLength == 0 { break }
            engine.append(buffer)
        }

        let text = try await engine.endSession()
        XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "empty TinyASR transcript")
        XCTAssertTrue(text.contains("Википед") || text.lowercased().contains("википед") || text.contains("энциклопед"),
                      "transcript was: \(text)")
    }

    private func bundledSample() -> URL? {
        if let resources = Bundle.main.resourceURL {
            let url = resources.appendingPathComponent("tinyasr-ru.wav")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }
}
