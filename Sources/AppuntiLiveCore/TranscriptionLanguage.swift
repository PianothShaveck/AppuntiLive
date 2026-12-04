import Foundation

public enum SpeechEngineKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case parakeetV3 = "parakeet-v3"
    case whisperLargeV3Turbo = "whisper-large-v3-turbo"
    case macWhisperCLI = "macwhisper-cli"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .parakeetV3:
            return "Nvidia Parakeet v3 (CoreML)"
        case .whisperLargeV3Turbo:
            return "Whisper Large v3 Turbo (WhisperKit)"
        case .macWhisperCLI:
            return "MacWhisper CLI (Opzionale)"
        }
    }

    public var shortName: String {
        switch self {
        case .parakeetV3:
            return "Parakeet v3"
        case .whisperLargeV3Turbo:
            return "Whisper Turbo"
        case .macWhisperCLI:
            return "MacWhisper CLI"
        }
    }

    public var supportsAllWhisperLanguages: Bool {
        self == .whisperLargeV3Turbo
    }
}

public struct TranscriptionLanguage: Identifiable, Hashable, Codable, Sendable {
    /// ISO 639-1 code (e.g. "it", "en", "ja", "zh") or "auto".
    public let code: String
    /// Native display name (e.g. "Italiano", "日本語", "中文").
    public let nativeName: String
    /// English display name (used in prompts / fallbacks).
    public let englishName: String
    /// Supported natively by Nvidia Parakeet TDT v3 (25 European languages + auto).
    public let supportedByParakeetV3: Bool

    public var id: String { code }

    public init(code: String, nativeName: String, englishName: String, supportedByParakeetV3: Bool) {
        self.code = code
        self.nativeName = nativeName
        self.englishName = englishName
        self.supportedByParakeetV3 = supportedByParakeetV3
    }

    public static let auto = TranscriptionLanguage(
        code: "auto",
        nativeName: "Auto",
        englishName: "Auto-detect",
        supportedByParakeetV3: true
    )

    /// All 25 languages natively supported by Nvidia Parakeet TDT v3 plus popular Whisper Large v3 Turbo languages.
    public static let all: [TranscriptionLanguage] = [
        .auto,
        // Parakeet v3 (25 European languages)
        TranscriptionLanguage(code: "it", nativeName: "Italiano", englishName: "Italian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "en", nativeName: "English", englishName: "English", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "es", nativeName: "Español", englishName: "Spanish", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "fr", nativeName: "Français", englishName: "French", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "de", nativeName: "Deutsch", englishName: "German", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "pt", nativeName: "Português", englishName: "Portuguese", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "nl", nativeName: "Nederlands", englishName: "Dutch", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "pl", nativeName: "Polski", englishName: "Polish", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "ro", nativeName: "Română", englishName: "Romanian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "ru", nativeName: "Русский", englishName: "Russian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "uk", nativeName: "Українська", englishName: "Ukrainian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "cs", nativeName: "Čeština", englishName: "Czech", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "sk", nativeName: "Slovenčina", englishName: "Slovak", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "hu", nativeName: "Magyar", englishName: "Hungarian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "bg", nativeName: "Български", englishName: "Bulgarian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "hr", nativeName: "Hrvatski", englishName: "Croatian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "sl", nativeName: "Slovenščina", englishName: "Slovenian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "el", nativeName: "Ελληνικά", englishName: "Greek", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "sv", nativeName: "Svenska", englishName: "Swedish", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "da", nativeName: "Dansk", englishName: "Danish", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "fi", nativeName: "Suomi", englishName: "Finnish", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "et", nativeName: "Eesti", englishName: "Estonian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "lv", nativeName: "Latviešu", englishName: "Latvian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "lt", nativeName: "Lietuvių", englishName: "Lithuanian", supportedByParakeetV3: true),
        TranscriptionLanguage(code: "mt", nativeName: "Malti", englishName: "Maltese", supportedByParakeetV3: true),
        // Additional Whisper Large v3 Turbo languages
        TranscriptionLanguage(code: "zh", nativeName: "中文", englishName: "Chinese", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "ja", nativeName: "日本語", englishName: "Japanese", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "ko", nativeName: "한국어", englishName: "Korean", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "ar", nativeName: "العربية", englishName: "Arabic", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "tr", nativeName: "Türkçe", englishName: "Turkish", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "hi", nativeName: "हिन्दी", englishName: "Hindi", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "no", nativeName: "Norsk", englishName: "Norwegian", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "ca", nativeName: "Català", englishName: "Catalan", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "he", nativeName: "עברית", englishName: "Hebrew", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "id", nativeName: "Bahasa Indonesia", englishName: "Indonesian", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "vi", nativeName: "Tiếng Việt", englishName: "Vietnamese", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "th", nativeName: "ไทย", englishName: "Thai", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "fa", nativeName: "فارسی", englishName: "Persian", supportedByParakeetV3: false),
        TranscriptionLanguage(code: "sr", nativeName: "Српски", englishName: "Serbian", supportedByParakeetV3: false),
    ]

    public static let parakeetLanguages: [TranscriptionLanguage] = all.filter(\.supportedByParakeetV3)

    public static func forCode(_ code: String) -> TranscriptionLanguage {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let found = all.first(where: { $0.code == normalized }) {
            return found
        }
        return TranscriptionLanguage(
            code: normalized.isEmpty ? "auto" : normalized,
            nativeName: normalized.isEmpty ? "Auto" : normalized.uppercased(),
            englishName: normalized.isEmpty ? "Auto-detect" : normalized.uppercased(),
            supportedByParakeetV3: false
        )
    }

    public static func languages(for engine: SpeechEngineKind) -> [TranscriptionLanguage] {
        switch engine {
        case .parakeetV3, .macWhisperCLI:
            return parakeetLanguages
        case .whisperLargeV3Turbo:
            return all
        }
    }
}
