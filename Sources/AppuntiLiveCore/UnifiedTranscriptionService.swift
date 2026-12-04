import Foundation

public actor UnifiedTranscriptionService: TranscriptionBackend {
    private let parakeet: FluidParakeetEngine
    private let whisper: WhisperKitEngine
    private let diarizer: VoiceprintDiarizer
    private let macWhisper: MacWhisperClient?
    private var engine: SpeechEngineKind
    private var enableDiarization: Bool
    private var speakerSession = UUID()

    public init(
        engine: SpeechEngineKind = .parakeetV3,
        enableDiarization: Bool = true,
        parakeet: FluidParakeetEngine = FluidParakeetEngine(),
        whisper: WhisperKitEngine = WhisperKitEngine(),
        diarizer: VoiceprintDiarizer = VoiceprintDiarizer(),
        macWhisper: MacWhisperClient? = MacWhisperClient()
    ) {
        self.engine = engine
        self.enableDiarization = enableDiarization
        self.parakeet = parakeet
        self.whisper = whisper
        self.diarizer = diarizer
        self.macWhisper = macWhisper
    }

    nonisolated var isMacWhisperCLIInstalled: Bool {
        macWhisper?.isCLIInstalled() == true
    }

    public func configure(
        engine: SpeechEngineKind, enableDiarization: Bool, macWhisperModelID: String? = nil,
        customParakeetDirectory: URL? = nil, customDiarizerDirectory: URL? = nil, customWhisperDirectory: URL? = nil
    ) async {
        await macWhisper?.configure(preferredModelID: macWhisperModelID)
        await parakeet.setCustomDirectory(customParakeetDirectory)
        await diarizer.setCustomDirectory(customDiarizerDirectory)
        await whisper.setCustomDirectory(customWhisperDirectory)
        self.engine = engine
        self.enableDiarization = enableDiarization
    }

    public func listMacWhisperModels(forceRefresh: Bool = false) async throws -> [MacWhisperModelOption] {
        guard let macWhisper else { throw AppuntiError.macWhisperNotFound }
        return try await macWhisper.listModels(forceRefresh: forceRefresh)
    }

    public func checkAvailability() async throws -> String {
        let engine = self.engine
        switch engine {
        case .parakeetV3:
            guard await parakeet.isModelInstalled() else { throw AppuntiError.modelNotInstalled(engine.shortName) }
            return engine.shortName
        case .whisperLargeV3Turbo:
            guard await whisper.isModelInstalled() else { throw AppuntiError.modelNotInstalled(engine.shortName) }
            return engine.shortName
        case .macWhisperCLI:
            guard let macWhisper else { throw AppuntiError.macWhisperNotFound }
            return try await macWhisper.checkAvailability()
        }
    }

    public func warmUp(language: String) async {
        switch engine {
        case .parakeetV3:
            if await parakeet.isModelInstalled() { try? await parakeet.loadInstalled() }
        case .whisperLargeV3Turbo:
            if await whisper.isModelInstalled() { try? await whisper.loadInstalled() }
        case .macWhisperCLI:
            return
        }
        if enableDiarization, await diarizer.isModelInstalled() { try? await diarizer.loadInstalled() }
    }

    public func transcribe(pcm16Mono16k: Data, language: String) async throws -> [RawTranscriptSegment] {
        try await transcribe(pcm16Mono16k: pcm16Mono16k, language: language, atTimeMs: 0)
    }

    func transcribe(pcm16Mono16k: Data, language: String, atTimeMs: Int) async throws -> [RawTranscriptSegment] {
        let engine = self.engine
        if engine == .macWhisperCLI {
            guard let macWhisper else { throw AppuntiError.macWhisperNotFound }
            return try await macWhisper.transcribe(pcm16Mono16k: pcm16Mono16k, language: language)
        }
        let samples = AudioFileDecoder.pcm16LittleEndianToFloat(pcm16Mono16k)
        return try await transcribeNative(
            samples, language: language, engine: engine, diarize: enableDiarization,
            speakerSession: speakerSession, atTimeMs: atTimeMs
        )
    }

    public func transcribeFile(at fileURL: URL, language: String) async throws -> [RawTranscriptSegment] {
        try await transcribeFile(at: fileURL, language: language, atTimeMs: 0)
    }

    func transcribeFile(at fileURL: URL, language: String, atTimeMs: Int) async throws -> [RawTranscriptSegment] {
        let engine = self.engine
        if engine == .macWhisperCLI {
            guard let macWhisper else { throw AppuntiError.macWhisperNotFound }
            return try await macWhisper.transcribeFile(at: fileURL, language: language)
        }
        let shouldDiarize = enableDiarization
        let session = speakerSession
        let samples = try await AudioFileDecoder.decodeToMono16kFloat(url: fileURL)
        return try await transcribeNative(
            samples, language: language, engine: engine, diarize: shouldDiarize, speakerSession: session, atTimeMs: atTimeMs
        )
    }

    private func transcribeNative(
        _ samples: [Float], language: String, engine: SpeechEngineKind, diarize: Bool, speakerSession: UUID, atTimeMs: Int
    ) async throws -> [RawTranscriptSegment] {
        let durationMs = samples.count / 16
        let segments: [RawTranscriptSegment]
        switch engine {
        case .parakeetV3:
            let result = try await parakeet.transcribe(samples16k: samples, language: language)
            guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            segments = [RawTranscriptSegment(
                start: result.words.first?.start ?? 0, end: result.words.last?.end ?? durationMs,
                text: result.text, words: result.words
            )]
        case .whisperLargeV3Turbo:
            segments = try await whisper.transcribe(samples16k: samples, language: language)
        case .macWhisperCLI:
            throw AppuntiError.macWhisperNotFound
        }
        try Task.checkCancellation()
        guard !segments.isEmpty, diarize, await diarizer.isModelInstalled(), self.speakerSession == speakerSession else {
            return segments
        }

        let spans: [DiarizedSpan]
        do {
            spans = try await diarizer.diarize(samples16k: samples, atTimeSeconds: Double(atTimeMs) / 1_000).map {
                DiarizedSpan(startMs: $0.startMs - atTimeMs, endMs: $0.endMs - atTimeMs,
                             speakerId: $0.speakerId, speakerLabel: $0.speakerLabel)
            }
        } catch {
            try Task.checkCancellation()
            return segments
        }
        guard !spans.isEmpty else { return segments }

        if engine == .parakeetV3, let segment = segments.first {
            return VoiceprintDiarizer.assignSpeakers(
                to: segment.words ?? [], fullText: segment.text, durationMs: durationMs, diarizedSpans: spans
            )
        }
        return segments.flatMap { segment in
            if let words = segment.words, !words.isEmpty {
                return VoiceprintDiarizer.assignSpeakers(
                    to: words, fullText: segment.text, durationMs: durationMs, diarizedSpans: spans
                )
            }
            guard let speaker = VoiceprintDiarizer.bestSpan(start: segment.start, end: segment.end, in: spans) else {
                return [segment]
            }
            return [RawTranscriptSegment(
                id: segment.id, start: segment.start, end: segment.end, text: segment.text,
                speaker: speaker.speakerLabel, words: segment.words, speakerId: speaker.speakerId
            )]
        }
    }

    public func exportVoiceprints() async -> [SpeakerVoiceprint] {
        await diarizer.exportVoiceprints()
    }

    public func restoreVoiceprints(_ voiceprints: [SpeakerVoiceprint]) async {
        speakerSession = UUID()
        await diarizer.restoreVoiceprints(voiceprints)
    }

    public func resetSpeakerState() async {
        speakerSession = UUID()
        await diarizer.reset()
    }
}
