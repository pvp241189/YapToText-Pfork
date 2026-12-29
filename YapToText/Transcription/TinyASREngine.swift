import Foundation
import AVFoundation

/// Bundled TinyASR backend. Audio is converted to 16 kHz mono float as it arrives and
/// buffered; the accurate full-context file pass runs once at endSession, matching how
/// YapToText already uses Whisper. Live partials are not produced.
final class TinyASREngine: TranscriptionEngine, @unchecked Sendable {
    let displayName: String
    /// Same comma-separated dictionary terms Whisper receives as promptBias. Passed to
    /// TinyASR as the context title with score 2.5 (higher scores repeated words in testing).
    var promptBias: String?

    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private var language = "ru"
    private var cancelled = false

    private static let sampleRate: Double = 16_000
    private static let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                                    sampleRate: sampleRate,
                                                    channels: 1, interleaved: false)!
    /// Measured fastest on the reporter's M3 Max.
    static let threadCount: UInt32 = 4
    static let contextScore: Float = 2.5
    static let fileBeam: UInt32 = 4
    static let modelFileName = "en-ru-uk.tzf"
    static let vadFileName = "silero_vad.onnx"
    static let modelID = "tinyasr-en-ru-uk"

    private static let inferenceLock = NSLock()
    nonisolated(unsafe) private static var cachedModels: OpaquePointer?
    nonisolated(unsafe) private static var cachedASRPath: String?
    nonisolated(unsafe) private static var cachedVADPath: String?

    init(modelName: String = "TinyASR (English, Russian, Ukrainian)") {
        self.displayName = modelName
    }

    var modelLoadingDetail: String? {
        Self.modelsAreWarm ? nil : String(localized: "Loading the speech model…")
    }

    private static var modelsAreWarm: Bool {
        inferenceLock.lock(); defer { inferenceLock.unlock() }
        return cachedModels != nil
    }

    func isAvailable() async -> Bool { Self.modelURLs() != nil }

    func prepare(localeIdentifier: String, progress: (@Sendable (Double) -> Void)?) async throws {
        guard Self.modelURLs() != nil else { throw unavailableError() }
        progress?(1.0)
    }

    func beginSession(localeIdentifier: String,
                      onUpdate: @escaping @Sendable (TranscriptionUpdate) -> Void) async throws {
        guard Self.modelURLs() != nil else { throw unavailableError() }
        guard let code = TinyASRLanguage.code(from: localeIdentifier) else {
            throw TranscriptionError.unavailable(String(localized: "TinyASR does not support this language."))
        }
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        cancelled = false
        language = code
        lock.unlock()

        Task.detached(priority: .userInitiated) {
            _ = try? TinyASREngine.sharedModels()
        }
    }

    func append(_ rawBuffer: AVAudioPCMBuffer) {
        let buffer = WhisperEngine.monoChannel0(rawBuffer) ?? rawBuffer
        lock.lock()
        if converter == nil || converterInputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: TinyASREngine.targetFormat)
            converterInputFormat = buffer.format
        }
        guard let converter else { lock.unlock(); return }
        lock.unlock()

        let ratio = TinyASREngine.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1024
        guard let converted = AVAudioPCMBuffer(pcmFormat: TinyASREngine.targetFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: converted, error: &conversionError) { _, outStatus in
            if consumed { outStatus.pointee = .noDataNow; return nil }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, conversionError == nil,
              let channel = converted.floatChannelData else {
            yapdiag("tinyasr append: conversion FAILED status=\(status.rawValue) err=\(conversionError?.localizedDescription ?? "nil") from=\(buffer.format)")
            return
        }

        let frames = Int(converted.frameLength)
        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: frames))
        lock.unlock()
    }

    func endSession() async throws -> String {
        lock.lock()
        let audio = samples
        let lang = language
        let bias = promptBias
        samples.removeAll()
        converter = nil
        converterInputFormat = nil
        let stop = cancelled
        lock.unlock()

        guard !stop else { return "" }
        guard Self.modelURLs() != nil else { throw unavailableError() }
        guard audio.count > Int(TinyASREngine.sampleRate / 2) else { return "" }

        yapdiag(String(format: "tinyasr endSession: samples=%d (%.2fs) lang=%@",
                       audio.count, Double(audio.count) / TinyASREngine.sampleRate, lang))

        let isCancelled: () -> Bool = { [weak self] in
            guard let self else { return true }
            self.lock.lock(); defer { self.lock.unlock() }
            return self.cancelled
        }
        let peak = Double(WhisperEngine.peakWindowRMS(audio))
        WhisperEngine.lastMeasuredPeak = peak
        let analysis = SpeechEnhancer.analyze(audio, sampleRate: TinyASREngine.sampleRate)
        let speech = Double(max(analysis.speechLevel, 1e-6))
        let floor = Double(max(analysis.noiseFloor, 1e-6))
        let snrDB = 20 * log10(speech / floor)
        InputHealth.record(snrDB: snrDB, peak: peak)
        return try await Task.detached(priority: .userInitiated) {
            try TinyASREngine.transcribe(audio: audio, language: lang, contextTitle: bias, isCancelled: isCancelled)
        }.value
    }

    func cancel() async {
        lock.lock()
        cancelled = true
        samples.removeAll()
        converter = nil
        converterInputFormat = nil
        lock.unlock()
    }

    // MARK: Model files

    static func modelURLs() -> (asr: URL, vad: URL)? {
        guard let asr = locate(modelFileName), let vad = locate(vadFileName) else { return nil }
        return (asr, vad)
    }

    static func modelsAvailable() -> Bool { modelURLs() != nil }

    private static func locate(_ fileName: String) -> URL? {
        if let resources = Bundle.main.resourceURL {
            let bundled = resources.appendingPathComponent("Models/\(fileName)")
            if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        }
        let downloaded = Persistence.modelsDirectory.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: downloaded.path) { return downloaded }
        return nil
    }

    static func warm() {
        Task.detached(priority: .utility) {
            _ = try? TinyASREngine.sharedModels()
        }
    }

    static func evictCachedModels() {
        inferenceLock.lock(); defer { inferenceLock.unlock() }
        if let models = cachedModels { tinyasr_free(models) }
        cachedModels = nil
        cachedASRPath = nil
        cachedVADPath = nil
    }

    private static func sharedModels() throws -> OpaquePointer {
        inferenceLock.lock()
        defer { inferenceLock.unlock() }
        return try loadModelsLocked()
    }

    /// Caller must hold inferenceLock.
    private static func loadModelsLocked() throws -> OpaquePointer {
        guard let urls = modelURLs() else {
            throw TranscriptionError.unavailable(String(localized: "TinyASR models are missing from this build."))
        }
        if let models = cachedModels, cachedASRPath == urls.asr.path, cachedVADPath == urls.vad.path {
            return models
        }
        if let old = cachedModels { tinyasr_free(old) }
        cachedModels = nil
        cachedASRPath = nil
        cachedVADPath = nil

        var err = [CChar](repeating: 0, count: 512)
        let loaded: OpaquePointer? = urls.asr.path.withCString { asrPath in
            urls.vad.path.withCString { vadPath in
                tinyasr_load_file(asrPath, vadPath, &err, err.count)
            }
        }
        guard let loaded else {
            let reason = String(cString: err)
            throw TranscriptionError.unavailable(reason.isEmpty
                ? String(localized: "TinyASR could not load its models.")
                : reason)
        }
        tinyasr_set_threads(loaded, threadCount)
        cachedModels = loaded
        cachedASRPath = urls.asr.path
        cachedVADPath = urls.vad.path
        return loaded
    }

    /// Full-context file pass over a finished recording.
    static func transcribe(audio: [Float], language: String, contextTitle: String?,
                           isCancelled: () -> Bool = { false }) throws -> String {
        inferenceLock.lock()
        defer { inferenceLock.unlock() }
        let models = try loadModelsLocked()
        var err = [CChar](repeating: 0, count: 512)
        let file: OpaquePointer? = language.withCString { lang in
            tinyasr_file_new(models, lang, fileBeam, &err, err.count)
        }
        guard let file else {
            let reason = String(cString: err)
            throw TranscriptionError.unavailable(reason.isEmpty
                ? String(localized: "TinyASR could not start transcription.")
                : reason)
        }
        defer { tinyasr_file_free(file) }

        if let contextTitle, !contextTitle.isEmpty {
            contextTitle.withCString { title in
                tinyasr_file_set_context(file, title, nil, nil, contextScore)
            }
        }

        var pieces: [String] = []
        func collectReady() {
            while let json = tinyasr_file_next(file) {
                let text = transcript(fromJSON: String(cString: json))
                if !text.isEmpty { pieces.append(text) }
            }
        }

        let chunk = 1600
        var offset = 0
        audio.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            while offset < buffer.count {
                if isCancelled() { return }
                let take = min(chunk, buffer.count - offset)
                tinyasr_file_push(file, base.advanced(by: offset), take)
                offset += take
                collectReady()
            }
        }
        if isCancelled() { return "" }
        tinyasr_file_finish(file)
        collectReady()
        return pieces.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Join TinyASR word JSON into a plain transcript. `join: true` means no space before the word.
    static func transcript(fromJSON json: String) -> String {
        guard let data = json.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return json.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var out = ""
        for row in rows {
            guard let text = row["text"] as? String, !text.isEmpty else { continue }
            let join = (row["join"] as? Bool) ?? false
            if out.isEmpty || join {
                out += text
            } else {
                out += " " + text
            }
        }
        return out
    }

    private func unavailableError() -> TranscriptionError {
        .unavailable(String(localized: "TinyASR models are missing from this build."))
    }
}
