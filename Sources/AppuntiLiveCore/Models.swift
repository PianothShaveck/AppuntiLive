import Foundation

// MARK: - Audio Devices

public struct AudioInputDevice: Identifiable, Hashable, Sendable {
    public let id: UInt32
    public let uid: String
    public let name: String
    public let channelCount: Int
    public let sampleRate: Double
    public let isDefault: Bool
    public let isVirtual: Bool

    public init(
        id: UInt32,
        uid: String,
        name: String,
        channelCount: Int,
        sampleRate: Double,
        isDefault: Bool,
        isVirtual: Bool = false
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.channelCount = channelCount
        self.sampleRate = sampleRate
        self.isDefault = isDefault
        self.isVirtual = isVirtual
    }
}

// MARK: - Audio Segmentation

public struct AudioSegment: Sendable, Equatable {
    /// Absolute session timestamp (ms) of the first sample in `pcm16Mono16k` (including overlap context).
    public let windowStartMs: Int
    /// Absolute session timestamp (ms) where newly captured speech starts (boundary after overlap).
    public let newSpeechStartMs: Int
    /// Absolute session timestamp (ms) of the last sample in `pcm16Mono16k`.
    public let endMs: Int
    /// 16 kHz, 16-bit signed little-endian mono PCM audio bytes.
    public let pcm16Mono16k: Data

    public init(windowStartMs: Int, newSpeechStartMs: Int, endMs: Int, pcm16Mono16k: Data) {
        self.windowStartMs = windowStartMs
        self.newSpeechStartMs = newSpeechStartMs
        self.endMs = endMs
        self.pcm16Mono16k = pcm16Mono16k
    }
}

// MARK: - Raw Transcript Models

public struct RawTranscriptWord: Codable, Sendable, Equatable {
    public let start: Int
    public let end: Int
    public let text: String

    public init(start: Int, end: Int, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct RawTranscriptSegment: Codable, Sendable, Equatable {
    public let id: String?
    public let start: Int
    public let end: Int
    public let text: String
    public let speaker: String?
    public let words: [RawTranscriptWord]?
    public let speakerId: String?

    public init(
        id: String? = nil,
        start: Int,
        end: Int,
        text: String,
        speaker: String? = nil,
        words: [RawTranscriptWord]? = nil,
        speakerId: String? = nil
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
        self.words = words
        self.speakerId = speakerId
    }
}

public struct RawTranscriptResponse: Codable, Sendable {
    public let segments: [RawTranscriptSegment]
    public let text: String?

    public init(segments: [RawTranscriptSegment], text: String? = nil) {
        self.segments = segments
        self.text = text
    }
}

// MARK: - Persistent Speaker Voiceprints

public struct SpeakerVoiceprint: Codable, Equatable, Sendable {
    /// Session-scoped speaker identifier (e.g. "speaker-1").
    public let speakerId: String
    /// Default label (e.g. "Speaker 1").
    public let defaultLabel: String
    /// L2-normalized 256-dim acoustic embedding centroid.
    public let embedding: [Float]
    /// Total speech duration (seconds) accumulated into this centroid.
    public let durationSeconds: Float

    public init(speakerId: String, defaultLabel: String, embedding: [Float], durationSeconds: Float) {
        self.speakerId = speakerId
        self.defaultLabel = defaultLabel
        self.embedding = embedding
        self.durationSeconds = durationSeconds
    }
}

// MARK: - Reconciled Transcript

public struct TranscriptEntry: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let startMs: Int
    public let endMs: Int
    /// Stable session-scoped speaker identifier (e.g. "speaker-1", or "named:Marco").
    public let speakerId: String
    /// Default display name for this speaker (e.g. "Speaker 1" or recognized voiceprint name).
    public let defaultSpeakerLabel: String
    public let text: String

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        speakerId: String,
        defaultSpeakerLabel: String,
        text: String
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.speakerId = speakerId
        self.defaultSpeakerLabel = defaultSpeakerLabel
        self.text = text
    }

    public var formattedTimestamp: String {
        Self.formatTimestamp(ms: startMs)
    }

    public static func formatTimestamp(ms: Int) -> String {
        let totalSeconds = max(0, ms / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

public struct SpeakerItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let defaultLabel: String
    public let customName: String

    public init(id: String, defaultLabel: String, customName: String) {
        self.id = id
        self.defaultLabel = defaultLabel
        self.customName = customName
    }

    public var displayName: String {
        customName.isEmpty ? defaultLabel : customName
    }
}

// MARK: - Summary Notes & Codex Patch Schema

public struct NoteTopic: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var title: String
    public var bullets: [String]
    public var updatedAt: Date

    public init(id: String, title: String, bullets: [String], updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.bullets = bullets
        self.updatedAt = updatedAt
    }
}

public struct NoteOperation: Equatable, Codable, Sendable {
    public enum Action: String, Codable, Sendable {
        case add
        case update
        case remove
    }

    public let action: Action
    public let id: String
    public let title: String?
    public let bullets: [String]?

    public init(action: Action, id: String, title: String? = nil, bullets: [String]? = nil) {
        self.action = action
        self.id = id
        self.title = title
        self.bullets = bullets
    }
}

public struct SummaryPatch: Equatable, Codable, Sendable {
    public let operations: [NoteOperation]

    public init(operations: [NoteOperation]) {
        self.operations = operations
    }
}

public struct TranscriptInputLine: Equatable, Codable, Sendable {
    public let speaker: String
    public let timestamp: String
    public let text: String

    public init(speaker: String, timestamp: String, text: String) {
        self.speaker = speaker
        self.timestamp = timestamp
        self.text = text
    }
}

// MARK: - Session Persistence & Recovery

public struct PersistedSession: Codable, Equatable, Sendable {
    public let version: Int
    public let id: UUID
    public let createdAt: Date
    public let updatedAt: Date
    public let transcript: [TranscriptEntry]
    public let topics: [NoteTopic]
    public let speakerCustomNames: [String: String]
    public let summarizedCount: Int
    public let summarizedTail: TranscriptEntry?
    public let sessionTimeOffsetMs: Int
    public let elapsedSeconds: Int
    public let nextSpeakerNumber: Int
    public let speakerVoiceprints: [SpeakerVoiceprint]
    public let savedAudioPath: String?

    public init(
        version: Int = 2,
        id: UUID = UUID(),
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        transcript: [TranscriptEntry],
        topics: [NoteTopic],
        speakerCustomNames: [String: String],
        summarizedCount: Int,
        summarizedTail: TranscriptEntry?,
        sessionTimeOffsetMs: Int,
        elapsedSeconds: Int,
        nextSpeakerNumber: Int,
        speakerVoiceprints: [SpeakerVoiceprint] = [],
        savedAudioPath: String? = nil
    ) {
        self.version = version
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.transcript = transcript
        self.topics = topics
        self.speakerCustomNames = speakerCustomNames
        self.summarizedCount = summarizedCount
        self.summarizedTail = summarizedTail
        self.sessionTimeOffsetMs = sessionTimeOffsetMs
        self.elapsedSeconds = elapsedSeconds
        self.nextSpeakerNumber = nextSpeakerNumber
        self.speakerVoiceprints = speakerVoiceprints
        self.savedAudioPath = savedAudioPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        transcript = try c.decodeIfPresent([TranscriptEntry].self, forKey: .transcript) ?? []
        topics = try c.decodeIfPresent([NoteTopic].self, forKey: .topics) ?? []
        speakerCustomNames = try c.decodeIfPresent([String: String].self, forKey: .speakerCustomNames) ?? [:]
        summarizedCount = try c.decodeIfPresent(Int.self, forKey: .summarizedCount) ?? 0
        summarizedTail = try c.decodeIfPresent(TranscriptEntry.self, forKey: .summarizedTail)
        sessionTimeOffsetMs = try c.decodeIfPresent(Int.self, forKey: .sessionTimeOffsetMs) ?? 0
        elapsedSeconds = try c.decodeIfPresent(Int.self, forKey: .elapsedSeconds) ?? 0
        nextSpeakerNumber = try c.decodeIfPresent(Int.self, forKey: .nextSpeakerNumber) ?? 1
        speakerVoiceprints = try c.decodeIfPresent([SpeakerVoiceprint].self, forKey: .speakerVoiceprints) ?? []
        savedAudioPath = try c.decodeIfPresent(String.self, forKey: .savedAudioPath)
    }

    public var isEmpty: Bool {
        transcript.isEmpty && topics.isEmpty && speakerCustomNames.isEmpty
            && speakerVoiceprints.isEmpty && savedAudioPath == nil
    }
}

public struct SavedSessionSummary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let updatedAt: Date
    public let title: String
    public let topicCount: Int
    public let transcriptCount: Int

    public init(
        id: UUID,
        url: URL,
        updatedAt: Date,
        title: String,
        topicCount: Int,
        transcriptCount: Int
    ) {
        self.id = id
        self.url = url
        self.updatedAt = updatedAt
        self.title = title
        self.topicCount = topicCount
        self.transcriptCount = transcriptCount
    }
}

// MARK: - App State & Settings

public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case summary = "Riassunto"
    case transcript = "Trascrizione"

    public var id: String { rawValue }
}

public struct MacWhisperModelOption: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let size: String
    public let isDefaultInMacWhisper: Bool

    public init(id: String, name: String, size: String = "", isDefaultInMacWhisper: Bool = false) {
        self.id = id
        self.name = name
        self.size = size
        self.isDefaultInMacWhisper = isDefaultInMacWhisper
    }

    public var isParakeet: Bool {
        id.localizedCaseInsensitiveContains("parakeet") || name.localizedCaseInsensitiveContains("parakeet")
    }

    public var supportsAllWhisperLanguages: Bool {
        !isParakeet
    }

    public var displayLabel: String {
        if size.isEmpty || size == "-" || name.localizedCaseInsensitiveContains(size) {
            return name
        }
        return "\(name) (\(size))"
    }
}

public enum SummaryProviderKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case codexCLI = "codex-cli"
    case geminiAPI = "gemini-api"
    case openAIAPI = "openai-api"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codexCLI:
            return "Codex CLI (ChatGPT)"
        case .geminiAPI:
            return "Google Gemini API"
        case .openAIAPI:
            return "OpenAI / Compatible API"
        }
    }
}

public enum CodexModelOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case gpt6Luna = "gpt-6-luna"
    case gpt62Sol = "gpt-6.2-sol"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gpt6Luna:
            return "GPT-6 Luna (fast)"
        case .gpt62Sol:
            return "GPT-6.2 Sol"
        }
    }
}

/// Kept for source compatibility; `AppSettings.transcriptionLanguageCode` supports all Parakeet & Whisper languages.
public enum LanguageOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case italian = "it"
    case auto = "auto"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .italian:
            return "Italiano"
        case .auto:
            return "Auto"
        }
    }
}

public enum SessionPhase: Equatable, Sendable {
    case idle
    case warmingUp
    case recording
    case finishing
    case importing(String)
    case error(String)

    public var isActive: Bool {
        switch self {
        case .recording, .finishing, .importing:
            return true
        case .idle, .warmingUp, .error:
            return false
        }
    }

    public var isImporting: Bool {
        if case .importing = self { return true }
        return false
    }
}

public struct AppSettings: Equatable, Codable, Sendable {
    public var uiLanguage: AppLanguage
    public var speechEngine: SpeechEngineKind
    /// Optional explicit model ID when `speechEngine == .macWhisperCLI` (from `mw models list`).
    public var macWhisperModelID: String?
    /// Optional user-selected local model folders to reuse already-downloaded models without duplicating gigabytes.
    public var customParakeetDirectory: String?
    public var customDiarizerDirectory: String?
    public var customWhisperDirectory: String?
    /// ISO 639-1 code (e.g. "it", "en", "ja", "zh") or "auto".
    public var transcriptionLanguageCode: String
    public var enableSpeakerDiarization: Bool
    /// Opt-in audio recording: FALSE by default so zero audio is saved unless explicitly enabled.
    public var saveAudioRecording: Bool
    public var summaryProvider: SummaryProviderKind
    public var codexModel: CodexModelOption
    public var geminiModel: String
    public var openAIModel: String
    public var openAIBaseURL: String
    public var summaryIntervalSeconds: Int
    public var maxSegmentSeconds: Int
    public var autoSummarize: Bool
    public var autoCheckUpdates: Bool
    public var skippedUpdateVersion: String?

    /// Backwards-compatible computed accessor for older callers/tests.
    public var language: LanguageOption {
        get { transcriptionLanguageCode == "auto" ? .auto : .italian }
        set { transcriptionLanguageCode = newValue.rawValue }
    }

    public init(
        uiLanguage: AppLanguage = .system,
        speechEngine: SpeechEngineKind = .parakeetV3,
        macWhisperModelID: String? = nil,
        customParakeetDirectory: String? = nil,
        customDiarizerDirectory: String? = nil,
        customWhisperDirectory: String? = nil,
        transcriptionLanguageCode: String = "it",
        enableSpeakerDiarization: Bool = true,
        saveAudioRecording: Bool = false,
        summaryProvider: SummaryProviderKind = .codexCLI,
        codexModel: CodexModelOption = .gpt6Luna,
        geminiModel: String = "gemini-3.5-flash-lite",
        openAIModel: String = "gpt-6-luna",
        openAIBaseURL: String = "https://api.openai.com/v1",
        summaryIntervalSeconds: Int = 60,
        maxSegmentSeconds: Int = 35,
        autoSummarize: Bool = true,
        autoCheckUpdates: Bool = true,
        skippedUpdateVersion: String? = nil
    ) {
        self.uiLanguage = uiLanguage
        self.speechEngine = speechEngine
        self.macWhisperModelID = macWhisperModelID
        self.customParakeetDirectory = customParakeetDirectory
        self.customDiarizerDirectory = customDiarizerDirectory
        self.customWhisperDirectory = customWhisperDirectory
        self.transcriptionLanguageCode = transcriptionLanguageCode
        self.enableSpeakerDiarization = enableSpeakerDiarization
        self.saveAudioRecording = saveAudioRecording
        self.summaryProvider = summaryProvider
        self.codexModel = codexModel
        self.geminiModel = geminiModel
        self.openAIModel = openAIModel
        self.openAIBaseURL = openAIBaseURL
        self.summaryIntervalSeconds = summaryIntervalSeconds
        self.maxSegmentSeconds = maxSegmentSeconds
        self.autoSummarize = autoSummarize
        self.autoCheckUpdates = autoCheckUpdates
        self.skippedUpdateVersion = skippedUpdateVersion
    }

    private enum CodingKeys: String, CodingKey {
        case uiLanguage, speechEngine, macWhisperModelID
        case customParakeetDirectory, customDiarizerDirectory, customWhisperDirectory
        case transcriptionLanguageCode, language
        case enableSpeakerDiarization, saveAudioRecording
        case summaryProvider, codexModel, geminiModel, openAIModel, openAIBaseURL
        case summaryIntervalSeconds, maxSegmentSeconds, autoSummarize
        case autoCheckUpdates, skippedUpdateVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uiLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .uiLanguage) ?? .system
        speechEngine = try c.decodeIfPresent(SpeechEngineKind.self, forKey: .speechEngine) ?? .parakeetV3
        macWhisperModelID = try c.decodeIfPresent(String.self, forKey: .macWhisperModelID)
        customParakeetDirectory = try c.decodeIfPresent(String.self, forKey: .customParakeetDirectory)
        customDiarizerDirectory = try c.decodeIfPresent(String.self, forKey: .customDiarizerDirectory)
        customWhisperDirectory = try c.decodeIfPresent(String.self, forKey: .customWhisperDirectory)
        if let code = try c.decodeIfPresent(String.self, forKey: .transcriptionLanguageCode) {
            transcriptionLanguageCode = code
        } else if let legacy = try c.decodeIfPresent(LanguageOption.self, forKey: .language) {
            transcriptionLanguageCode = legacy.rawValue
        } else {
            transcriptionLanguageCode = "it"
        }
        enableSpeakerDiarization = try c.decodeIfPresent(Bool.self, forKey: .enableSpeakerDiarization) ?? true
        saveAudioRecording = try c.decodeIfPresent(Bool.self, forKey: .saveAudioRecording) ?? false
        summaryProvider = try c.decodeIfPresent(SummaryProviderKind.self, forKey: .summaryProvider) ?? .codexCLI
        codexModel = try c.decodeIfPresent(CodexModelOption.self, forKey: .codexModel) ?? .gpt6Luna
        geminiModel = try c.decodeIfPresent(String.self, forKey: .geminiModel) ?? "gemini-3.5-flash-lite"
        openAIModel = try c.decodeIfPresent(String.self, forKey: .openAIModel) ?? "gpt-6-luna"
        openAIBaseURL = try c.decodeIfPresent(String.self, forKey: .openAIBaseURL) ?? "https://api.openai.com/v1"
        summaryIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .summaryIntervalSeconds) ?? 60
        maxSegmentSeconds = try c.decodeIfPresent(Int.self, forKey: .maxSegmentSeconds) ?? 35
        autoSummarize = try c.decodeIfPresent(Bool.self, forKey: .autoSummarize) ?? true
        autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        skippedUpdateVersion = try c.decodeIfPresent(String.self, forKey: .skippedUpdateVersion)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uiLanguage, forKey: .uiLanguage)
        try c.encode(speechEngine, forKey: .speechEngine)
        try c.encodeIfPresent(macWhisperModelID, forKey: .macWhisperModelID)
        try c.encodeIfPresent(customParakeetDirectory, forKey: .customParakeetDirectory)
        try c.encodeIfPresent(customDiarizerDirectory, forKey: .customDiarizerDirectory)
        try c.encodeIfPresent(customWhisperDirectory, forKey: .customWhisperDirectory)
        try c.encode(transcriptionLanguageCode, forKey: .transcriptionLanguageCode)
        try c.encode(enableSpeakerDiarization, forKey: .enableSpeakerDiarization)
        try c.encode(saveAudioRecording, forKey: .saveAudioRecording)
        try c.encode(summaryProvider, forKey: .summaryProvider)
        try c.encode(codexModel, forKey: .codexModel)
        try c.encode(geminiModel, forKey: .geminiModel)
        try c.encode(openAIModel, forKey: .openAIModel)
        try c.encode(openAIBaseURL, forKey: .openAIBaseURL)
        try c.encode(summaryIntervalSeconds, forKey: .summaryIntervalSeconds)
        try c.encode(maxSegmentSeconds, forKey: .maxSegmentSeconds)
        try c.encode(autoSummarize, forKey: .autoSummarize)
        try c.encode(autoCheckUpdates, forKey: .autoCheckUpdates)
        try c.encodeIfPresent(skippedUpdateVersion, forKey: .skippedUpdateVersion)
    }
}

// MARK: - Dependency & Model Status

public enum DependencyID: String, CaseIterable, Identifiable, Sendable {
    case parakeetV3
    case speakerDiarizer
    case whisperLargeV3Turbo
    case codexCLI
    case blackHole2ch

    public var id: String { rawValue }
}

public enum DependencyInstallState: Equatable, Sendable {
    case unknown
    case notInstalled
    case installing(progress: Double, detail: String)
    case installed(detail: String)
    case failed(String)

    public var isInstalled: Bool {
        if case .installed = self { return true }
        return false
    }

    public var isInstalling: Bool {
        if case .installing = self { return true }
        return false
    }
}

// MARK: - Lock-free Audio Level Publisher (zero SwiftUI graph invalidation)

public final class AudioLevelMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var level: Float = 0

    public init() {}

    public func set(_ newValue: Float) {
        let clamped = newValue.isFinite ? min(1, max(0, newValue)) : 0
        lock.withLock { level = clamped }
    }

    public func current() -> Float {
        lock.withLock { level }
    }
}

// MARK: - Errors & Backend Protocols

public enum AppuntiError: LocalizedError, Sendable {
    case macWhisperNotFound
    case parakeetModelNotFound
    case modelNotInstalled(String)
    case transcriptionFailed(String)
    case codexNotFound
    case summarizationFailed(String)
    case audioCaptureFailed(String)
    case microphonePermissionDenied
    case audioImportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .macWhisperNotFound:
            return "MacWhisper CLI (mw) not found."
        case .parakeetModelNotFound:
            return "Nvidia Parakeet v3 model not found."
        case .modelNotInstalled(let name):
            return "\(name) not installed. Open Models & Dependencies to download it."
        case .transcriptionFailed(let msg):
            return "Transcription error: \(msg)"
        case .codexNotFound:
            return "Codex CLI not found (~/.local/bin/codex)."
        case .summarizationFailed(let msg):
            return "Codex summary error: \(msg)"
        case .audioCaptureFailed(let msg):
            return "Audio error: \(msg)"
        case .microphonePermissionDenied:
            return "Microphone permission denied. Enable it in System Settings → Privacy & Security → Microphone."
        case .audioImportFailed(let msg):
            return "Audio import error: \(msg)"
        }
    }
}

public protocol TranscriptionBackend: Sendable {
    func checkAvailability() async throws -> String
    func warmUp(language: String) async
    func transcribe(pcm16Mono16k: Data, language: String) async throws -> [RawTranscriptSegment]
    func transcribeFile(at fileURL: URL, language: String) async throws -> [RawTranscriptSegment]
    func exportVoiceprints() async -> [SpeakerVoiceprint]
    func restoreVoiceprints(_ voiceprints: [SpeakerVoiceprint]) async
    func resetSpeakerState() async
}

public extension TranscriptionBackend {
    func exportVoiceprints() async -> [SpeakerVoiceprint] { [] }
    func restoreVoiceprints(_ voiceprints: [SpeakerVoiceprint]) async {}
    func resetSpeakerState() async {}
}

public protocol SummarizationBackend: Sendable {
    func checkAvailability() throws -> URL
    func summarize(
        currentTopics: [NoteTopic],
        newLines: [TranscriptInputLine],
        speakerNames: [String: String],
        outputLanguage: ResolvedLanguage,
        model: CodexModelOption
    ) async throws -> SummaryPatch
}

public extension SummarizationBackend {
    func summarize(
        currentTopics: [NoteTopic],
        newLines: [TranscriptInputLine],
        speakerNames: [String: String],
        model: CodexModelOption
    ) async throws -> SummaryPatch {
        try await summarize(
            currentTopics: currentTopics,
            newLines: newLines,
            speakerNames: speakerNames,
            outputLanguage: .it,
            model: model
        )
    }
}
