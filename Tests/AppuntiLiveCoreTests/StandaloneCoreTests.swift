import Foundation
import XCTest
@testable import AppuntiLiveCore

final class StandaloneCoreTests: XCTestCase {
    func testSpeakerAssignmentUsesOverlapThenNearestAndKeepsReturningSpeakerID() {
        let spans = [
            DiarizedSpan(startMs: 0, endMs: 1_000, speakerId: "speaker-1", speakerLabel: "Speaker 1"),
            DiarizedSpan(startMs: 1_000, endMs: 1_801_000, speakerId: "speaker-2", speakerLabel: "Speaker 2"),
            DiarizedSpan(startMs: 1_803_000, endMs: 1_804_000, speakerId: "speaker-1", speakerLabel: "Speaker 1")
        ]
        let words = [
            RawTranscriptWord(start: 30, end: 220, text: "Hello"),
            RawTranscriptWord(start: 880, end: 1_020, text: "again."),
            RawTranscriptWord(start: 960, end: 1_150, text: "My"),
            RawTranscriptWord(start: 1_200, end: 1_570, text: "turn"),
            RawTranscriptWord(start: 1_570, end: 1_580, text: "."),
            RawTranscriptWord(start: 1_802_700, end: 1_802_900, text: "Back"),
            RawTranscriptWord(start: 1_803_100, end: 1_803_400, text: "now."),
            RawTranscriptWord(start: 1_806_000, end: 1_806_200, text: "Unknown.")
        ]
        let segments = VoiceprintDiarizer.assignSpeakers(
            to: words, fullText: "", durationMs: 1_807_000, diarizedSpans: spans
        )
        XCTAssertEqual(segments.map(\.speaker), ["Speaker 1", "Speaker 2", "Speaker 1", nil])
        XCTAssertEqual(segments.map(\.speakerId), ["speaker-1", "speaker-2", "speaker-1", nil])
        XCTAssertEqual(segments.map(\.text), ["Hello again.", "My turn.", "Back now.", "Unknown."])
        XCTAssertEqual(segments.map(\.start), [30, 960, 1_802_700, 1_806_000])
        XCTAssertEqual(segments.map(\.end), [1_020, 1_580, 1_803_400, 1_806_200])
        XCTAssertEqual(segments.flatMap { $0.words ?? [] }, words)

        let reconciler = SpeakerReconciler()
        let first = reconciler.reconcile(rawSegments: [segments[0]], windowStartMs: 0, newSpeechStartMs: 0)
        let other = reconciler.reconcile(rawSegments: [segments[1]], windowStartMs: 1_000, newSpeechStartMs: 1_000)
        let returning = reconciler.reconcile(
            rawSegments: [segments[2]], windowStartMs: 1_803_000, newSpeechStartMs: 1_803_000
        )
        XCTAssertEqual(first.map(\.speakerId), ["speaker-1"])
        XCTAssertEqual(other.map(\.speakerId), ["speaker-2"])
        XCTAssertEqual(returning.map(\.speakerId), ["speaker-1"])
    }

    func testSpeakerAssignmentHandlesUntimedTextAndEmptyAudio() {
        let spans = [
            DiarizedSpan(startMs: 250, endMs: 450, speakerId: "speaker-1", speakerLabel: "Speaker 1"),
            DiarizedSpan(startMs: 500, endMs: 1_200, speakerId: "speaker-2", speakerLabel: "Speaker 2")
        ]
        let segments = VoiceprintDiarizer.assignSpeakers(to: [], fullText: "Untimed text.", durationMs: 1_250, diarizedSpans: spans)
        XCTAssertEqual(segments, [
            RawTranscriptSegment(start: 0, end: 1_250, text: "Untimed text.", speaker: "Speaker 2", speakerId: "speaker-2")
        ])
        XCTAssertTrue(VoiceprintDiarizer.assignSpeakers(to: [], fullText: " ", durationMs: 0, diarizedSpans: []).isEmpty)
    }

    func testSpeakerAssignmentPreservesOriginalSpacingForJapanese() {
        let spans = [
            DiarizedSpan(startMs: 0, endMs: 800, speakerId: "speaker-1", speakerLabel: "Speaker 1"),
            DiarizedSpan(startMs: 800, endMs: 1_500, speakerId: "speaker-2", speakerLabel: "Speaker 2")
        ]
        let words = [
            RawTranscriptWord(start: 0, end: 350, text: "おはよう"),
            RawTranscriptWord(start: 350, end: 700, text: "ございます。"),
            RawTranscriptWord(start: 900, end: 1_500, text: "こんにちは。")
        ]
        let segments = VoiceprintDiarizer.assignSpeakers(
            to: words, fullText: "おはようございます。こんにちは。", durationMs: 1_500, diarizedSpans: spans
        )
        XCTAssertEqual(segments.map(\.text), ["おはようございます。", "こんにちは。"])
    }

    @MainActor
    func testDiarizerRestoresNormalizedVoiceprintsWithoutModels() async {
        let diarizer = VoiceprintDiarizer()
        let embedding = [Float(1)] + Array(repeating: Float(0), count: 255)
        let first = SpeakerVoiceprint(speakerId: "Speaker 2", defaultLabel: "Speaker 2", embedding: embedding, durationSeconds: 12)
        let second = SpeakerVoiceprint(speakerId: "speaker-10", defaultLabel: "Speaker 10", embedding: embedding, durationSeconds: 15)
        await diarizer.restoreVoiceprints([second, first])
        let exported = await diarizer.exportVoiceprints()
        XCTAssertEqual(exported.map(\.speakerId), ["speaker-2", "speaker-10"])
        XCTAssertEqual(exported.map(\.embedding), [embedding, embedding])
        XCTAssertEqual(exported.map(\.durationSeconds), [12, 15])
        await diarizer.reset()
        let reset = await diarizer.exportVoiceprints()
        XCTAssertTrue(reset.isEmpty)
    }

    @MainActor
    func testWhisperAvailabilityAndWarmupDoNotCreateModelCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let whisper = WhisperKitEngine(downloadBase: directory)
        let service = UnifiedTranscriptionService(engine: .whisperLargeV3Turbo, whisper: whisper, macWhisper: nil)
        defer { try? FileManager.default.removeItem(at: directory) }

        let installed = await whisper.isModelInstalled()
        XCTAssertFalse(installed)
        do {
            _ = try await service.checkAvailability()
            XCTFail("An empty cache must report the model as missing")
        } catch AppuntiError.modelNotInstalled(let name) {
            XCTAssertEqual(name, SpeechEngineKind.whisperLargeV3Turbo.shortName)
        }
        await service.warmUp(language: "auto")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    @MainActor
    func testWhisperDetectsModelsAndTokenizerInCustomMacWhisperCache() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let custom = directory.appendingPathComponent("MacWhisper/whisperkit")
        let model = custom.appendingPathComponent(
            "models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3-v20240930_626MB"
        )
        for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            let bundle = model.appendingPathComponent("\(name).mlmodelc")
            try files.createDirectory(at: bundle, withIntermediateDirectories: true)
            try Data().write(to: bundle.appendingPathComponent("coremldata.bin"))
        }
        let tokenizer = custom.appendingPathComponent("models/openai/whisper-large-v3")
        try files.createDirectory(at: tokenizer, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: tokenizer.appendingPathComponent("tokenizer.json"))
        let defaultCache = directory.appendingPathComponent("default")
        let whisper = WhisperKitEngine(downloadBase: defaultCache)
        await whisper.setCustomDirectory(custom)
        let missingTokenizerConfig = await whisper.isModelInstalled()
        XCTAssertFalse(missingTokenizerConfig)

        try Data("{}".utf8).write(to: tokenizer.appendingPathComponent("tokenizer_config.json"))
        let installed = await whisper.isModelInstalled()
        XCTAssertTrue(installed)
        XCTAssertFalse(files.fileExists(atPath: defaultCache.path))

        await whisper.setCustomDirectory(nil)
        let defaultInstalled = await whisper.isModelInstalled()
        XCTAssertFalse(defaultInstalled)
    }

    @MainActor
    func testControllerTracksSelectedMacWhisperModelLanguageSupport() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = LiveSessionController(persistence: SessionPersistence(baseDirectory: directory))
        controller.settings = AppSettings(speechEngine: .macWhisperCLI, transcriptionLanguageCode: "ja")
        XCTAssertTrue(controller.activeAudioSupportsAllWhisperLanguages)
        let turbo = MacWhisperModelOption(id: "whisperkit:large-v3-turbo", name: "Large v3 Turbo", isDefaultInMacWhisper: true)
        let parakeet = MacWhisperModelOption(id: "parakeet-pro:nvidia_parakeet-v3", name: "Parakeet v3")
        controller.macWhisperModels = [turbo, parakeet]
        XCTAssertFalse(controller.activeAudioSupportsAllWhisperLanguages)

        controller.selectMacWhisperModel(turbo.id)
        XCTAssertTrue(controller.activeAudioSupportsAllWhisperLanguages)
        XCTAssertEqual(controller.settings.transcriptionLanguageCode, "ja")

        controller.selectMacWhisperModel(parakeet.id)
        XCTAssertFalse(controller.activeAudioSupportsAllWhisperLanguages)
        XCTAssertEqual(controller.settings.transcriptionLanguageCode, "auto")

        controller.selectMacWhisperModel("openai:whisper-1")
        XCTAssertTrue(controller.activeAudioSupportsAllWhisperLanguages)
        controller.settings.speechEngine = .parakeetV3
        XCTAssertFalse(controller.activeAudioSupportsAllWhisperLanguages)
        controller.settings.speechEngine = .whisperLargeV3Turbo
        XCTAssertTrue(controller.activeAudioSupportsAllWhisperLanguages)
    }

    func testAppSettingsRoundTripsMacWhisperModelAndCustomDirectories() throws {
        let settings = AppSettings(
            speechEngine: .macWhisperCLI, macWhisperModelID: "openai:whisper-1",
            customParakeetDirectory: "/Volumes/Models/Parakeet v3",
            customDiarizerDirectory: "/Volumes/Models/Speaker Diarization",
            customWhisperDirectory: "/Volumes/Models/WhisperKit", transcriptionLanguageCode: "ja"
        )
        let encoded = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: encoded), settings)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)), AppSettings())
    }

    func testTranscriptionLanguageCatalogAndLocalizations() {
        let parakeet = TranscriptionLanguage.languages(for: .parakeetV3)
        XCTAssertEqual(parakeet.filter { $0.code != "auto" }.count, 25)
        XCTAssertEqual(Set(parakeet.map(\.code)).count, 26)
        XCTAssertEqual(TranscriptionLanguage.forCode(" IT ").nativeName, "Italiano")
        let whisperOnly = ["zh", "ja", "ko"]
        let whisper = TranscriptionLanguage.languages(for: .whisperLargeV3Turbo)
        for code in whisperOnly {
            XCTAssertTrue(whisper.contains { $0.code == code })
            XCTAssertFalse(parakeet.contains { $0.code == code })
        }
        let languages = AppLanguage.allCases.filter { $0 != .system }
        let translations = languages.map { L10n($0).startRecording }
        XCTAssertEqual(translations.count, 7)
        XCTAssertEqual(Set(translations).count, 7)
        XCTAssertTrue(translations.allSatisfy { !$0.isEmpty })
    }

    func testUpdateVersionsCompareNumerically() {
        XCTAssertEqual(AppUpdater.compareSemVer("1.0.0", "1.0.1"), .orderedAscending)
        XCTAssertEqual(AppUpdater.compareSemVer("1.2.0", "1.10.0"), .orderedAscending)
        XCTAssertEqual(AppUpdater.compareSemVer("v1.0.0", "1.0.0"), .orderedSame)
        XCTAssertEqual(AppUpdater.compareSemVer("1.10.0", "1.2.0"), .orderedDescending)
    }

    func testRecorderCreatesAACOnlyOnStartAndCanDiscardAnEntireClip() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = base.appendingPathComponent("Recordings")
        let recorder = SessionAudioRecorder(baseDirectory: base)
        defer { try? files.removeItem(at: base) }
        XCTAssertFalse(files.fileExists(atPath: folder.path))
        XCTAssertNil(recorder.stop(keepFile: false))

        let id = UUID()
        let kept = try recorder.start(sessionID: id)
        recorder.append(pcm16Mono16k: Data(repeating: 8, count: 32_000))
        XCTAssertEqual(recorder.stop(keepFile: true), kept)
        XCTAssertEqual(kept.pathExtension, "m4a")
        XCTAssertGreaterThan(try Data(contentsOf: kept).count, 0)
        recorder.deleteFile(at: kept)

        let discarded = try recorder.start(sessionID: id)
        XCTAssertNotEqual(discarded, kept)
        recorder.append(pcm16Mono16k: Data(repeating: 8, count: 32_000))
        XCTAssertTrue(files.fileExists(atPath: discarded.path))
        XCTAssertNil(recorder.stop(keepFile: false))
        XCTAssertTrue(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testCloudProvidersParseStructuredPatchesAndUseSharedPrompt() throws {
        let patch = SummaryPatch(operations: [
            NoteOperation(action: .update, id: "scheduling", title: "Rendez-vous", bullets: ["Marie confirme jeudi."])
        ])
        let json = String(decoding: try JSONEncoder().encode(patch), as: UTF8.self)
        let gemini = try JSONSerialization.data(withJSONObject: [
            "candidates": [["content": ["parts": [["thought": true, "text": "reasoning"], ["text": json]]]]]
        ])
        let openAI = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": json]]]
        ])
        XCTAssertEqual(try CloudAPISummarizer.parseGeminiResponse(gemini), patch)
        XCTAssertEqual(try CloudAPISummarizer.parseOpenAIResponse(openAI), patch)
        XCTAssertThrowsError(try CloudAPISummarizer.parseOpenAIResponse(Data(#"{"choices":[]}"#.utf8)))
        XCTAssertThrowsError(try CloudAPISummarizer.parseGeminiResponse(Data(#"{"candidates":[]}"#.utf8)))

        for language in AppLanguage.allCases where language != .system {
            let prompt = try CodexSummarizer.buildPrompt(
                currentTopics: [], newLines: [TranscriptInputLine(speaker: "Speaker 1", timestamp: "00:01", text: "Hello")],
                speakerNames: ["Speaker 1": "Marie"], outputLanguage: language.resolved
            )
            XCTAssertTrue(prompt.contains(language.resolved.promptLanguageName))
            XCTAssertTrue(prompt.contains(#""mappa_speaker":{"Speaker 1":"Marie"}"#))
            let geminiRequest = try CloudAPISummarizer.makeGeminiRequest(prompt: prompt, apiKey: "gemini-secret")
            let openAIRequest = try CloudAPISummarizer.makeOpenAIRequest(
                prompt: prompt, apiKey: "openai-secret", baseURL: "https://example.test/v1/"
            )
            XCTAssertEqual(geminiRequest.url?.path, "/v1beta/models/gemini-3.5-flash-lite:generateContent")
            XCTAssertEqual(geminiRequest.value(forHTTPHeaderField: "x-goog-api-key"), "gemini-secret")
            XCTAssertEqual(openAIRequest.url?.path, "/v1/chat/completions")
            XCTAssertEqual(openAIRequest.value(forHTTPHeaderField: "Authorization"), "Bearer openai-secret")

            let geminiBody = try requestBody(geminiRequest)
            let geminiContents = try XCTUnwrap(geminiBody["contents"] as? [[String: [[String: String]]]])
            XCTAssertEqual(geminiContents.first?["parts"]?.first?["text"], prompt)
            let geminiConfig = try XCTUnwrap(geminiBody["generationConfig"] as? [String: Any])
            XCTAssertEqual(geminiConfig["responseMimeType"] as? String, "application/json")
            let geminiSchema = try XCTUnwrap(geminiConfig["responseSchema"] as? [String: Any])
            XCTAssertEqual(geminiSchema["type"] as? String, "OBJECT")
            XCTAssertNil(geminiSchema["additionalProperties"])

            let openAIBody = try requestBody(openAIRequest)
            XCTAssertEqual(openAIBody["model"] as? String, "gpt-6-luna")
            let messages = try XCTUnwrap(openAIBody["messages"] as? [[String: String]])
            XCTAssertEqual(messages.first?["content"], prompt)
            let responseFormat = try XCTUnwrap(openAIBody["response_format"] as? [String: Any])
            XCTAssertEqual(responseFormat["type"] as? String, "json_schema")
            let responseSchema = try XCTUnwrap(responseFormat["json_schema"] as? [String: Any])
            XCTAssertEqual(responseSchema["strict"] as? Bool, true)
        }
    }

    func testSessionV1MissingNewFieldsAndV2RoundTrip() throws {
        let dateDecoder = JSONDecoder()
        let old = try dateDecoder.decode(PersistedSession.self, from: Data(#"{"version":1,"elapsedSeconds":8}"#.utf8))
        XCTAssertEqual(old.version, 1)
        XCTAssertEqual(old.elapsedSeconds, 8)
        XCTAssertTrue(old.speakerVoiceprints.isEmpty)
        XCTAssertNil(old.savedAudioPath)

        let speaker = SpeakerVoiceprint(speakerId: "speaker-1", defaultLabel: "Speaker 1", embedding: [1, 0], durationSeconds: 3)
        let new = PersistedSession(
            transcript: [], topics: [], speakerCustomNames: [:], summarizedCount: 0, summarizedTail: nil,
            sessionTimeOffsetMs: 3_000, elapsedSeconds: 3, nextSpeakerNumber: 2,
            speakerVoiceprints: [speaker], savedAudioPath: "/tmp/example.m4a"
        )
        XCTAssertEqual(new.version, 2)
        XCTAssertEqual(try dateDecoder.decode(PersistedSession.self, from: JSONEncoder().encode(new)), new)
    }

    private func requestBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
