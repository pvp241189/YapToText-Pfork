import Foundation

/// Maps YapToText locale identifiers onto the language codes of the bundled TinyASR
/// en-ru-uk model. TinyASR recognizes exactly one language per pass and never guesses,
/// so unsupported or auto-detect locales return nil and the caller falls back to Whisper.
enum TinyASRLanguage {
    static let supportedCodes: Set<String> = ["en", "ru", "uk"]

    /// ISO 639-1 code TinyASR should use, or nil when this locale is not in the bundled model.
    static func code(from localeIdentifier: String) -> String? {
        let trimmed = localeIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "auto" else { return nil }
        let locale = Locale(identifier: trimmed)
        let raw = locale.language.languageCode?.identifier.lowercased()
            ?? trimmed.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() }
        guard let raw, supportedCodes.contains(raw) else { return nil }
        return raw
    }
}
