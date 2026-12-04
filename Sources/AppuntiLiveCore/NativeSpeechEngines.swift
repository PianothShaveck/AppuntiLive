import FluidAudio
import Foundation
@preconcurrency import WhisperKit

public struct DiarizedSpan: Equatable, Sendable {
    public let startMs: Int
    public let endMs: Int
    public let speakerId: String
    public let speakerLabel: String

    public init(startMs: Int, endMs: Int, speakerId: String, speakerLabel: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.speakerId = speakerId
        self.speakerLabel = speakerLabel
    }
}

public actor VoiceprintDiarizer {
    private let diarizer = DiarizerManager(config: DiarizerConfig(
        clusteringThreshold: 0.7, minSpeechDuration: 0.8, minEmbeddingUpdateDuration: 1.5, minSilenceGap: 0.4
    ))
    private let modelDirectory = DiarizerModels.defaultModelsDirectory()
    private var download: Task<Void, Error>?

    public init() {}

    public func isModelInstalled() -> Bool {
        DiarizerModels.requiredModelNames.allSatisfy {
            modelBundleExists(modelDirectory.appendingPathComponent($0))
        }
    }

    public func downloadAndLoad(onProgress: @escaping @Sendable (Double, String) -> Void) async throws {
        if let download { return try await download.value }
        let task = Task {
            onProgress(0, "Downloading speaker diarization models")
            let models = try await DiarizerModels.download { progress in
                onProgress(progress.fractionCompleted, "Preparing speaker diarization models")
            }
            diarizer.initialize(models: models)
            onProgress(1, "Speaker diarization ready")
        }
        download = task
        defer { download = nil }
        try await task.value
    }

    func loadInstalled() throws {
        if diarizer.isAvailable { return }
        guard isModelInstalled() else { throw AppuntiError.modelNotInstalled("Speaker diarization") }
        let models = try DiarizerModels.load(
            localSegmentationModel: modelDirectory.appendingPathComponent(ModelNames.Diarizer.segmentationFile),
            localEmbeddingModel: modelDirectory.appendingPathComponent(ModelNames.Diarizer.embeddingFile)
        )
        diarizer.initialize(models: models)
    }

    public func diarize(samples16k: [Float], atTimeSeconds: TimeInterval) async throws -> [DiarizedSpan] {
        try Task.checkCancellation()
        try loadInstalled()
        let result = try diarizer.performCompleteDiarization(samples16k, sampleRate: 16_000, atTime: atTimeSeconds)
        return result.segments.compactMap { segment in
            guard let number = Self.speakerNumber(segment.speakerId) else { return nil }
            return DiarizedSpan(
                startMs: milliseconds(Double(segment.startTimeSeconds)),
                endMs: milliseconds(Double(segment.endTimeSeconds)),
                speakerId: "speaker-\(number)", speakerLabel: "Speaker \(number)"
            )
        }
    }

    public func exportVoiceprints() -> [SpeakerVoiceprint] {
        diarizer.speakerManager.getSpeakerList().compactMap { speaker in
            guard let number = Self.speakerNumber(speaker.id) else { return nil }
            return SpeakerVoiceprint(
                speakerId: "speaker-\(number)", defaultLabel: "Speaker \(number)",
                embedding: speaker.currentEmbedding, durationSeconds: speaker.duration
            )
        }.sorted { $0.speakerId.compare($1.speakerId, options: .numeric) == .orderedAscending }
    }

    public func restoreVoiceprints(_ voiceprints: [SpeakerVoiceprint]) {
        reset()
        let speakers = voiceprints.compactMap { voiceprint -> Speaker? in
            guard let number = Self.speakerNumber(voiceprint.speakerId),
                  voiceprint.embedding.count == SpeakerManager.embeddingSize,
                  voiceprint.embedding.allSatisfy(\.isFinite),
                  voiceprint.embedding.contains(where: { $0 != 0 }),
                  voiceprint.durationSeconds.isFinite, voiceprint.durationSeconds >= 0 else { return nil }
            return Speaker(
                id: String(number), name: voiceprint.defaultLabel,
                currentEmbedding: voiceprint.embedding, duration: voiceprint.durationSeconds
            )
        }
        diarizer.initializeKnownSpeakers(speakers)
    }

    public func reset() {
        diarizer.speakerManager.reset()
    }

    private static func speakerNumber(_ id: String) -> Int? {
        let digits = id.replacingOccurrences(of: #"^speaker[\s_-]*"#, with: "", options: [.regularExpression, .caseInsensitive])
        guard let number = Int(digits), number > 0, number < Int.max else { return nil }
        return number
    }

    public static func assignSpeakers(
        to words: [RawTranscriptWord], fullText: String, durationMs: Int, diarizedSpans: [DiarizedSpan]
    ) -> [RawTranscriptSegment] {
        let spans = diarizedSpans.filter { $0.endMs > $0.startMs }
        let words = words.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let first = words.first else {
            guard !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let speaker = bestSpan(start: 0, end: durationMs, in: spans)
            return [RawTranscriptSegment(
                start: 0, end: durationMs, text: fullText, speaker: speaker?.speakerLabel, speakerId: speaker?.speakerId
            )]
        }

        var groups: [RawTranscriptSegment] = []
        var speaker = bestSpan(start: first.start, end: first.end, in: spans)
        var group: [RawTranscriptWord] = []
        var cursor = fullText.startIndex
        func flush() {
            guard let first = group.first else { return }
            groups.append(RawTranscriptSegment(
                start: first.start, end: max(first.start + 1, group.map(\.end).max() ?? first.end),
                text: textForGroup(group, in: fullText, cursor: &cursor), speaker: speaker?.speakerLabel, words: group,
                speakerId: speaker?.speakerId
            ))
        }

        for word in words {
            let match = bestSpan(start: word.start, end: word.end, in: spans)
            if match?.speakerId != speaker?.speakerId {
                flush()
                group.removeAll(keepingCapacity: true)
                speaker = match
            }
            group.append(word)
        }
        flush()
        return groups
    }

    static func bestSpan(start: Int, end: Int, in spans: [DiarizedSpan]) -> DiarizedSpan? {
        var best: DiarizedSpan?
        var bestOverlap = 0
        var bestDistance = 1_201
        for span in spans {
            let overlap = max(0, min(end, span.endMs) - max(start, span.startMs))
            let distance = max(0, span.startMs - end, start - span.endMs)
            if overlap > bestOverlap || (overlap == bestOverlap && distance < bestDistance) {
                best = span
                bestOverlap = overlap
                bestDistance = distance
            }
        }
        return best
    }
}

public actor FluidParakeetEngine {
    private let modelDirectory = AsrModels.defaultCacheDirectory(for: .v3)
    private var manager: AsrManager?
    private var loading: Task<Void, Error>?

    public init() {}

    public func isModelInstalled() -> Bool {
        AsrModels.modelsExist(at: modelDirectory, version: .v3)
    }

    public func downloadAndLoad(onProgress: @escaping @Sendable (Double, String) -> Void) async throws {
        try await load(onProgress: onProgress)
    }

    func loadInstalled() async throws {
        try await load(onProgress: nil)
    }

    private func load(onProgress: (@Sendable (Double, String) -> Void)?) async throws {
        if let loading { return try await loading.value }
        if manager != nil { return }
        guard onProgress != nil || isModelInstalled() else { throw AppuntiError.modelNotInstalled("Parakeet v3") }
        let task = Task {
            let models: AsrModels
            if let onProgress {
                onProgress(0, "Downloading Parakeet v3")
                models = try await AsrModels.downloadAndLoad(version: .v3) { progress in
                    onProgress(progress.fractionCompleted, "Preparing Parakeet v3")
                }
            } else {
                models = try AsrModels.loadLocal(from: modelDirectory, version: .v3)
            }
            let manager = AsrManager()
            try await manager.loadModels(models)
            self.manager = manager
            onProgress?(1, "Parakeet v3 ready")
        }
        loading = task
        defer { loading = nil }
        try await task.value
    }

    public func transcribe(samples16k: [Float]) async throws -> (text: String, words: [RawTranscriptWord]) {
        try await transcribe(samples16k: samples16k, language: "auto")
    }

    func transcribe(samples16k: [Float], language: String) async throws -> (text: String, words: [RawTranscriptWord]) {
        guard !samples16k.isEmpty else { return ("", []) }
        try await loadInstalled()
        try Task.checkCancellation()
        guard let manager else { throw AppuntiError.modelNotInstalled("Parakeet v3") }
        var state = try TdtDecoderState(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(
            samples16k, decoderState: &state, language: Language(rawValue: language)
        )
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            RawTranscriptWord(start: milliseconds($0.startTime), end: milliseconds($0.endTime), text: $0.word)
        }
        return (result.text, words)
    }
}

public actor WhisperKitEngine {
    private static let variant = "large-v3-v20240930_626MB"
    private let downloadBase: URL
    private var kit: WhisperKit?
    private var loading: Task<Void, Error>?
    private var transcribing = false

    public init(downloadBase: URL? = nil) {
        self.downloadBase = downloadBase ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AppuntiLive/Models/WhisperKit", isDirectory: true)
    }

    private var cachedModels: URL {
        downloadBase.appendingPathComponent("models/argmaxinc/whisperkit-coreml/openai_whisper-\(Self.variant)")
    }

    private func tokenizerDirectory(in modelFolder: URL) -> URL? {
        let candidates = [
            downloadBase.appendingPathComponent("models/openai/whisper-large-v3"), downloadBase, modelFolder,
            modelFolder.appendingPathComponent("models/openai/whisper-large-v3")
        ]
        // Match WhisperKit's search order so a partial tokenizer cannot shadow a valid one.
        let files = FileManager.default
        guard let folder = candidates.first(where: { files.fileExists(atPath: $0.appendingPathComponent("tokenizer.json").path) }),
              files.isReadableFile(atPath: folder.appendingPathComponent("tokenizer_config.json").path) else { return nil }
        return folder
    }

    public func isModelInstalled() -> Bool {
        ["MelSpectrogram", "AudioEncoder", "TextDecoder"].allSatisfy { name in
            let model = ModelUtilities.detectModelURL(inFolder: cachedModels, named: name)
            return modelBundleExists(model)
        } && tokenizerDirectory(in: cachedModels) != nil
    }

    public func downloadAndLoad(onProgress: @escaping @Sendable (Double, String) -> Void) async throws {
        try await load(onProgress: onProgress)
    }

    func loadInstalled() async throws {
        try await load(onProgress: nil)
    }

    private func load(onProgress: (@Sendable (Double, String) -> Void)?) async throws {
        if let loading { return try await loading.value }
        if kit != nil { return }
        guard onProgress != nil || isModelInstalled() else { throw AppuntiError.modelNotInstalled("Whisper Turbo") }
        let task = Task {
            let folder: URL
            if let onProgress {
                onProgress(0, "Downloading Whisper Turbo")
                folder = try await WhisperKit.download(variant: Self.variant, downloadBase: downloadBase) {
                    onProgress($0.fractionCompleted * 0.9, "Downloading Whisper Turbo")
                }
            } else {
                folder = cachedModels
                guard let tokenizer = tokenizerDirectory(in: folder) else {
                    throw AppuntiError.modelNotInstalled("Whisper Turbo tokenizer")
                }
                // Validate local tokenizer files before WhisperKit's loader, which can fall back to the Hub.
                _ = try await AutoTokenizerWrapper.from(modelFolder: tokenizer)
            }
            onProgress?(0.9, "Loading Whisper Turbo")
            kit = try await WhisperKit(WhisperKitConfig(
                model: Self.variant, downloadBase: downloadBase, modelFolder: folder.path,
                verbose: false, prewarm: true, load: true, download: onProgress != nil
            ))
            onProgress?(1, "Whisper Turbo ready")
        }
        loading = task
        defer { loading = nil }
        try await task.value
    }

    public func transcribe(samples16k: [Float], language: String) async throws -> [RawTranscriptSegment] {
        guard !samples16k.isEmpty else { return [] }
        try await loadInstalled()
        try Task.checkCancellation()
        guard let kit else { throw AppuntiError.modelNotInstalled("Whisper Turbo") }
        guard !transcribing else { throw AppuntiError.transcriptionFailed("Whisper Turbo is already transcribing.") }
        transcribing = true
        defer { transcribing = false }
        let automatic = language == "auto"
        let options = DecodingOptions(
            language: automatic ? nil : language, detectLanguage: automatic, skipSpecialTokens: true,
            wordTimestamps: true, chunkingStrategy: .vad
        )
        let results = try await kit.transcribe(audioArray: samples16k, decodeOptions: options)
        return results.flatMap(\.segments).map { segment in
            RawTranscriptSegment(
                start: milliseconds(Double(segment.start)), end: milliseconds(Double(segment.end)),
                text: segment.text.trimmingCharacters(in: .whitespacesAndNewlines),
                words: segment.words?.map {
                    RawTranscriptWord(start: milliseconds(Double($0.start)), end: milliseconds(Double($0.end)), text: $0.word)
                }
            )
        }
    }
}

private func modelBundleExists(_ url: URL) -> Bool {
    let files = FileManager.default
    if url.pathExtension == "mlmodel" { return files.isReadableFile(atPath: url.path) }
    guard files.isReadableFile(atPath: url.appendingPathComponent("coremldata.bin").path),
          let contents = files.enumerator(at: url, includingPropertiesForKeys: nil) else { return false }
    return !contents.contains { ($0 as? URL)?.pathExtension == "partial" }
}

private func milliseconds(_ seconds: Double) -> Int {
    Int((seconds * 1_000).rounded())
}

private func textForGroup(_ words: [RawTranscriptWord], in fullText: String, cursor: inout String.Index) -> String {
    var matched = cursor
    for word in words {
        while matched < fullText.endIndex, fullText[matched].isWhitespace {
            matched = fullText.index(after: matched)
        }
        let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = fullText.range(of: text, options: .anchored, range: matched..<fullText.endIndex) else {
            cursor = fullText.endIndex
            return words.reduce("") {
                SpeakerReconciler.join($0, $1.text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        matched = range.upperBound
    }
    let text = fullText[cursor..<matched].trimmingCharacters(in: .whitespacesAndNewlines)
    cursor = matched
    return text
}
