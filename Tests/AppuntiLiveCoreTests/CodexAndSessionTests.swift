import Foundation
import XCTest
@testable import AppuntiLiveCore

final class CodexAndSessionTests: XCTestCase {
    func testStoreNormalizesAndAppliesIncrementalOperations() {
        var store = NoteStore()
        let time = Date(timeIntervalSince1970: 100)
        let added = store.apply(SummaryPatch(operations: [
            NoteOperation(action: .add, id: "", title: "  Riunione\n di lunedì  ", bullets: [" -  Ore  9:30", "•  Sala 2", "* ", "\n"]),
            NoteOperation(action: .add, id: "", title: "Riunione di lunedì", bullets: ["- Altra sezione"]),
            NoteOperation(action: .add, id: "documenti", title: "Documenti", bullets: ["Inviare il riepilogo"])
        ]), now: time)
        XCTAssertEqual(added, ["riunione-di-lunedi", "riunione-di-lunedi-2", "documenti"])
        XCTAssertEqual(store.topics.first?.title, "Riunione di lunedì")
        XCTAssertEqual(store.topics.first?.bullets, ["Ore 9:30", "Sala 2"])
        XCTAssertEqual(store.topics.first?.updatedAt, time)

        let later = time.addingTimeInterval(60)
        let changed = store.apply(SummaryPatch(operations: [
            NoteOperation(action: .update, id: "inesistente", title: "  RIUNIONE DI LUNEDÌ ", bullets: ["* Ore 10:00"]),
            NoteOperation(action: .add, id: "riunione-di-lunedi-2", title: "Seconda riunione"),
            NoteOperation(action: .remove, id: "documenti"),
            NoteOperation(action: .update, id: "scadenza", title: "Scadenza", bullets: ["Venerdì"]),
            NoteOperation(action: .update, id: "senza-dettagli", title: "Senza dettagli", bullets: [" • "])
        ]), now: later)

        XCTAssertEqual(changed, ["riunione-di-lunedi", "riunione-di-lunedi-2", "scadenza"])
        XCTAssertEqual(store.topics.map(\.id), ["riunione-di-lunedi", "riunione-di-lunedi-2", "scadenza"])
        XCTAssertEqual(store.topics.map(\.bullets), [["Ore 10:00"], ["Altra sezione"], ["Venerdì"]])
        XCTAssertTrue(store.topics.allSatisfy { $0.updatedAt == later })
        store.reset()
        XCTAssertTrue(store.topics.isEmpty)
    }

    func testMarkdownUsesCustomAndDefaultSpeakerNames() {
        let topic = NoteTopic(id: "riunione", title: "Prossima riunione", bullets: ["Ore 9:30"])
        let markdown = NoteStore.exportMarkdown(
            topics: [topic],
            transcript: [
                Self.entry("La sala è la 2."),
                TranscriptEntry(
                    startMs: 65_000, endMs: 66_000, speakerId: "speaker-2",
                    defaultSpeakerLabel: "Speaker 2", text: "Ricevuto."
                )
            ],
            speakerNames: ["speaker-1": "Marco Rossi"],
            date: Date(timeIntervalSince1970: 0)
        )
        XCTAssertTrue(markdown.contains("## Riassunto\n\n### Prossima riunione\n\n- Ore 9:30"))
        XCTAssertTrue(markdown.contains("## Trascrizione"))
        XCTAssertTrue(markdown.contains("[00:01] **Marco Rossi**: La sala è la 2."))
        XCTAssertTrue(markdown.contains("[01:05] **Speaker 2**: Ricevuto."))
    }

    func testReplaceSpeakerLabelRespectsWordBoundariesAndLiteralReplacement() {
        let time = Date(timeIntervalSince1970: 100)
        var store = NoteStore(topics: [
            NoteTopic(id: "changed", title: "Da SPEAKER 1", bullets: ["(Speaker 1), Speaker 10, èSpeaker 1, Speaker 1_"], updatedAt: time),
            NoteTopic(id: "unchanged", title: "Speaker 10", bullets: ["Speaker 11"], updatedAt: time)
        ])

        XCTAssertEqual(store.replaceSpeakerLabel(from: " Speaker 1 ", to: #" Marco $1\Rossi "#), ["changed"])
        XCTAssertEqual(store.topics[0].title, #"Da Marco $1\Rossi"#)
        XCTAssertEqual(store.topics[0].bullets, [#"(Marco $1\Rossi), Speaker 10, èSpeaker 1, Speaker 1_"#])
        XCTAssertGreaterThan(store.topics[0].updatedAt, time)
        XCTAssertEqual(store.topics[1].updatedAt, time)
        XCTAssertTrue(store.replaceSpeakerLabel(from: "Speaker 10", to: " ").isEmpty)
    }

    func testPersistenceRoundTripsSettingsCurrentAndHistory() throws {
        let persistence = try makePersistence()
        let reconciler = SpeakerReconciler()
        reconciler.restoreNextSpeakerNumber(10)
        let first = try XCTUnwrap(reconciler.reconcile(
            rawSegments: [RawTranscriptSegment(start: 0, end: 500, text: "Documento", speaker: "Speaker 1")],
            windowStartMs: 2000, newSpeechStartMs: 2000
        ).first)
        let session = PersistedSession(
            transcript: [first], topics: [NoteTopic(id: "documento", title: "Invio documento", bullets: ["Giovedì"])],
            speakerCustomNames: [first.speakerId: "Marco"], summarizedCount: 1, summarizedTail: first,
            sessionTimeOffsetMs: 2500, elapsedSeconds: 2, nextSpeakerNumber: reconciler.nextSpeakerNumber
        )
        let settings = AppSettings(transcriptionLanguageCode: "auto", codexModel: .gpt62Sol, autoSummarize: false)
        persistence.saveSettings(settings)
        persistence.saveCurrent(session)
        XCTAssertEqual(persistence.loadSettings(), settings)
        XCTAssertEqual(persistence.loadCurrent(), session)
        persistence.archiveAndClearCurrent(session)
        XCTAssertNil(persistence.loadCurrent())

        let summary = try XCTUnwrap(persistence.listArchivedSessions().first)
        XCTAssertEqual(summary.id, session.id)
        XCTAssertEqual(summary.title, "Invio documento")
        XCTAssertEqual(summary.transcriptCount, 1)
        XCTAssertEqual(summary.topicCount, 1)
        let restored = try XCTUnwrap(persistence.loadSession(at: summary.url))
        XCTAssertEqual(restored, session)
        persistence.saveCurrentSync(restored)
        XCTAssertEqual(persistence.loadCurrent(), session)

        reconciler.reset()
        reconciler.restoreNextSpeakerNumber(restored.nextSpeakerNumber)
        XCTAssertEqual(reconciler.nextSpeakerNumber, 11)
        reconciler.restoreNextSpeakerNumber(0)
        XCTAssertEqual(reconciler.nextSpeakerNumber, 1)
    }

    func testHistoryKeepsThirtyNewestSnapshots() throws {
        let persistence = try makePersistence()
        for index in 0..<33 {
            let session = PersistedSession(
                updatedAt: Date(timeIntervalSince1970: Double(index)), transcript: [Self.entry("Riga \(index)")],
                topics: [], speakerCustomNames: [:], summarizedCount: 0, summarizedTail: nil,
                sessionTimeOffsetMs: 2000, elapsedSeconds: 2, nextSpeakerNumber: 2
            )
            persistence.archiveAndClearCurrent(session)
        }

        let summaries = persistence.listArchivedSessions()
        XCTAssertEqual(summaries.map(\.title), (3..<33).reversed().map { "Riga \($0)" })
        XCTAssertTrue(summaries.allSatisfy { persistence.loadSession(at: $0.url) != nil })
    }

    func testParsePatchAcceptsActionsAndRejectsMalformedJSON() throws {
        let data = Data("""
        {"operations":[
          {"action":"add","id":"riunione","title":"Prossima riunione","bullets":["Ore 9:30"]},
          {"action":"update","id":"riunione","title":"Prossima riunione","bullets":["Ore 10:00"]},
          {"action":"remove","id":"vecchia","title":"","bullets":[]}
        ]}
        """.utf8)
        let patch = try CodexSummarizer.parsePatch(from: data)
        XCTAssertEqual(patch.operations.map(\.action), [.add, .update, .remove])
        XCTAssertEqual(patch.operations[1].bullets, ["Ore 10:00"])
        XCTAssertEqual(try CodexSummarizer.parsePatch(from: Data(#"{"operations":[]}"#.utf8)), SummaryPatch(operations: []))
        XCTAssertThrowsError(try CodexSummarizer.parsePatch(from: Data(#"{"operations":["#.utf8)))
        XCTAssertThrowsError(try CodexSummarizer.parsePatch(from: Data(#"{"operations":[{"action":"replace","id":"x"}]}"#.utf8)))
    }

    func testSchemaRequiresExactObjectFields() throws {
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: CodexSummarizer.schemaJSONData()) as? [String: Any])
        XCTAssertEqual(schema["type"] as? String, "object")
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        XCTAssertEqual(schema["required"] as? [String], ["operations"])
        let properties = try XCTUnwrap(schema["properties"] as? [String: [String: Any]])
        let operations = try XCTUnwrap(properties["operations"])
        XCTAssertEqual(operations["type"] as? String, "array")
        let operation = try XCTUnwrap(operations["items"] as? [String: Any])
        XCTAssertEqual(operation["type"] as? String, "object")
        XCTAssertEqual(operation["additionalProperties"] as? Bool, false)
        XCTAssertEqual(operation["required"] as? [String], ["action", "id", "title", "bullets"])
        let fields = try XCTUnwrap(operation["properties"] as? [String: [String: Any]])
        XCTAssertEqual(fields["action"]?["enum"] as? [String], ["add", "update", "remove"])
        XCTAssertEqual(fields["id"]?["type"] as? String, "string")
        XCTAssertEqual(fields["title"]?["type"] as? String, "string")
        XCTAssertEqual(fields["bullets"]?["type"] as? String, "array")
        XCTAssertEqual((fields["bullets"]?["items"] as? [String: String])?["type"], "string")
    }

    @MainActor
    func testCodexProcessStreamsLargePromptAndReadsBothPipes() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("codex")
        let script = #"""
        #!/bin/sh
        set -eu
        test -n "$HOME"
        test "$1" = exec
        test "$8" = gpt-6-luna
        shift
        while [ "$1" != "--output-schema" ]; do shift; done
        test -f "$2"
        test "$3" = "-o"
        test "$5" = "-"
        /usr/bin/head -c 262144 /dev/zero
        /usr/bin/head -c 262144 /dev/zero >&2
        /bin/cat > input.txt
        /usr/bin/grep -q '"nuova_trascrizione"' input.txt
        /usr/bin/grep -q '"mappa_speaker":{"Speaker 1":"Marco Rossi"}' input.txt
        /usr/bin/grep -q 'anche quando nuova_trascrizione è vuota' input.txt
        /usr/bin/grep -q 'PROMPT_END' input.txt
        printf '%s' '{"operations":[{"action":"add","id":"riga","title":"Nuova riga","bullets":["Ricevuta"]}]}' > "$4"
        """#
        try Data(script.utf8).write(to: executable)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let summarizer = CodexSummarizer(codexPath: executable.path)
        let patch = try await summarizer.summarize(
            currentTopics: [],
            newLines: [TranscriptInputLine(speaker: "Speaker 1", timestamp: "00:00", text: String(repeating: "a", count: 300_000) + "PROMPT_END")],
            speakerNames: ["Speaker 1": "Marco Rossi"], model: .gpt6Luna
        )
        XCTAssertEqual(patch.operations.first?.id, "riga")
        XCTAssertFalse(files.fileExists(atPath: folder.appendingPathComponent("input.txt").path))
    }

    @MainActor
    func testCodexCancellationRemovesWorkingDirectory() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("codex")
        let marker = executable.appendingPathExtension("started")
        let script = #"""
        #!/bin/sh
        pwd > "$0.started"
        exec /bin/sleep 30
        """#
        try Data(script.utf8).write(to: executable)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let summarizer = CodexSummarizer(codexPath: executable.path)
        let task = Task { try await summarizer.summarize(currentTopics: [], newLines: [], speakerNames: [:], model: .gpt6Luna) }
        defer { task.cancel() }
        try await waitUntil {
            guard let markerText = try? String(contentsOf: marker, encoding: .utf8) else { return false }
            return markerText.hasSuffix("\n")
        }
        let workingDirectory = try String(contentsOf: marker, encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        XCTAssertTrue(files.fileExists(atPath: workingDirectory))

        task.cancel()
        do {
            _ = try await task.value
            XCTFail("The running process should have been cancelled")
        } catch is CancellationError {
            XCTAssertFalse(files.fileExists(atPath: workingDirectory))
        }
    }

    @MainActor
    func testLaunchWarmsUpSelectedLanguage() async throws {
        let transcription = MockTranscription()
        let controller = LiveSessionController(
            transcriptionBackend: transcription, summarizationBackend: MockSummarization(),
            persistence: try makePersistence()
        )
        controller.settings.language = .auto
        controller.settings.autoCheckUpdates = false
        controller.prepareOnLaunch()

        try await waitUntil { await transcription.warmupLanguages == ["auto"] }
        XCTAssertEqual(controller.parakeetModelName, "parakeet-v3")
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.lastError)
    }

    @MainActor
    func testLaunchRestoresSessionAndCanSwapWithAnArchive() async throws {
        let persistence = try makePersistence()
        let first = Self.entry("Prima sessione.")
        let archived = PersistedSession(
            transcript: [first], topics: [], speakerCustomNames: [:], summarizedCount: 0, summarizedTail: nil,
            sessionTimeOffsetMs: 2_000, elapsedSeconds: 2, nextSpeakerNumber: 2
        )
        persistence.archiveAndClearCurrent(archived)
        let current = Self.entry("Sessione da recuperare.")
        let topic = NoteTopic(id: "topic", title: "Marco decide", bullets: ["Giovedì"])
        let saved = PersistedSession(
            transcript: [current], topics: [topic], speakerCustomNames: ["speaker-1": "Marco"],
            summarizedCount: 1, summarizedTail: current, sessionTimeOffsetMs: 12_500,
            elapsedSeconds: 12, nextSpeakerNumber: 9
        )
        persistence.saveSettings(AppSettings(transcriptionLanguageCode: "auto", autoSummarize: false, autoCheckUpdates: false))
        persistence.saveCurrentSync(saved)
        let controller = LiveSessionController(
            transcriptionBackend: MockTranscription(), summarizationBackend: MockSummarization(), persistence: persistence
        )

        controller.prepareOnLaunch()
        XCTAssertEqual(controller.settings.language, .auto)
        XCTAssertEqual(controller.transcript, saved.transcript)
        XCTAssertEqual(controller.topics, saved.topics)
        XCTAssertEqual(controller.speakerNameMapping(), ["Speaker 1": "Marco"])
        XCTAssertEqual(controller.elapsedSeconds, 12)
        controller.persistNowSync()
        let snapshot = try XCTUnwrap(persistence.loadCurrent())
        XCTAssertEqual(snapshot.id, saved.id)
        XCTAssertEqual(snapshot.summarizedTail, current)
        XCTAssertEqual(snapshot.summarizedCount, 1)
        XCTAssertEqual(snapshot.sessionTimeOffsetMs, 12_500)
        XCTAssertEqual(snapshot.nextSpeakerNumber, 9)

        controller.restoreArchivedSession(try XCTUnwrap(controller.archivedSessions.first))
        XCTAssertEqual(controller.transcript, [first])
        XCTAssertEqual(controller.elapsedSeconds, 2)
        XCTAssertTrue(controller.speakerCustomNames.isEmpty)
        XCTAssertEqual(persistence.loadCurrent()?.id, archived.id)
        try await waitUntil { controller.archivedSessions.contains { $0.id == saved.id } }

        controller.clearSession()
        XCTAssertTrue(controller.transcript.isEmpty)
        XCTAssertEqual(controller.elapsedSeconds, 0)
        XCTAssertNil(persistence.loadCurrent())
    }

    @MainActor
    func testRenameDuringRecordingUpdatesNotesAndResyncsAfterAnOlderPatch() async throws {
        let persistence = try makePersistence()
        let summarization = MockSummarization()
        let controller = LiveSessionController(
            transcriptionBackend: MockTranscription(), summarizationBackend: summarization,
            audioCapture: MockAudioCapture(), persistence: persistence
        )
        controller.settings.autoSummarize = false
        controller.settings.uiLanguage = .fr
        controller.transcript = [Self.entry("Da inviare giovedì.")]
        controller.topics = [NoteTopic(id: "task", title: "Speaker 1 decide", bullets: ["Speaker 10 riceve"])]
        controller.addPredefinedSpeaker(name: "  Marco  ")
        controller.renameSpeaker(speakerId: "speaker-10", to: "Elena")
        controller.addPredefinedSpeaker(name: "Anna")
        controller.renameSpeaker(speakerId: "named:Paolo", to: "Paolo Verdi")
        XCTAssertEqual(controller.knownSpeakers.map(\.id), ["speaker-1", "speaker-2", "speaker-10", "named:Paolo"])
        XCTAssertEqual(controller.knownSpeakers.last?.defaultLabel, "Paolo")
        controller.startRecording()
        try await waitUntil { controller.phase == .recording }
        controller.summarizeNow()
        try await waitUntil { await summarization.requests.count == 1 }

        controller.renameSpeaker(speakerId: "speaker-1", to: "Giulia")
        XCTAssertEqual(controller.phase, .recording)
        XCTAssertEqual(controller.topics.first?.title, "Giulia decide")
        XCTAssertEqual(controller.topics.first?.bullets, ["Elena riceve"])
        XCTAssertEqual(controller.recentlyUpdatedTopicIDs, ["task"])
        XCTAssertEqual(persistence.loadCurrent()?.speakerCustomNames["speaker-1"], "Giulia")
        XCTAssertEqual(persistence.loadCurrent()?.topics.first?.title, "Giulia decide")

        await summarization.complete(SummaryPatch(operations: [
            NoteOperation(action: .update, id: "task", title: "Decisione di Marco", bullets: ["Speaker 1 invia giovedì"])
        ]))
        try await waitUntil { !controller.isSummarizing }
        XCTAssertEqual(controller.topics.first?.title, "Decisione di Giulia")
        XCTAssertEqual(controller.topics.first?.bullets, ["Giulia invia giovedì"])
        controller.summarizeNow()
        try await waitUntil { await summarization.requests.count == 2 }

        let requests = await summarization.requests
        XCTAssertEqual(requests[0].speakerNames["Speaker 1"], "Marco")
        XCTAssertEqual(requests[0].outputLanguage, .fr)
        XCTAssertEqual(requests[1].speakerNames["Speaker 1"], "Giulia")
        XCTAssertTrue(requests[1].lines.isEmpty)
        await summarization.complete(SummaryPatch(operations: []))
        try await waitUntil { !controller.isSummarizing }
        controller.stopRecording()
        try await waitUntil { controller.phase == .idle }
        let count = await summarization.requests.count
        XCTAssertEqual(count, 2)
    }

    @MainActor
    func testImportTranscribesAndPersistsEachSequentialBatch() async throws {
        let persistence = try makePersistence()
        let original = Self.entry("Prima dell’importazione.")
        persistence.saveCurrentSync(PersistedSession(
            transcript: [original], topics: [], speakerCustomNames: ["speaker-4": "Marco"],
            summarizedCount: 1, summarizedTail: original, sessionTimeOffsetMs: 5_000,
            elapsedSeconds: 5, nextSpeakerNumber: 4
        ))
        let raw = (0..<72).map { index in
            RawTranscriptSegment(
                start: index * 1000, end: (index + 1) * 1000,
                text: "Intervento \(index)", speaker: index.isMultiple(of: 2) ? "Speaker 9" : "Speaker 12"
            )
        }
        let transcription = MockTranscription(fileResponse: raw)
        let summarization = MockSummarization()
        let controller = LiveSessionController(
            transcriptionBackend: transcription, summarizationBackend: summarization, persistence: persistence
        )
        controller.prepareOnLaunch()
        controller.settings.uiLanguage = .it
        controller.settings.language = .auto
        let audioURL = URL(fileURLWithPath: "/mock/riunione.wav")
        controller.importAudioFile(url: audioURL)
        try await waitUntil { await summarization.requests.count == 1 }
        XCTAssertEqual(controller.phase, .importing("Riassunto 1/3…"))
        let importedURL = await transcription.importedURL
        let importedLanguage = await transcription.importedLanguage
        XCTAssertEqual(importedURL, audioURL)
        XCTAssertEqual(importedLanguage, "auto")
        XCTAssertEqual(controller.transcript.count, 73)
        XCTAssertEqual(controller.transcript[1].startMs, 5_000)
        XCTAssertEqual(controller.transcript[1].speakerId, "speaker-4")
        XCTAssertEqual(controller.transcript[2].speakerId, "speaker-5")
        XCTAssertEqual(controller.elapsedSeconds, 77)
        XCTAssertEqual(persistence.loadCurrent()?.transcript, controller.transcript)
        XCTAssertEqual(persistence.loadCurrent()?.summarizedCount, 1)

        await summarization.complete(SummaryPatch(operations: [
            NoteOperation(action: .add, id: "tema", title: "Primo tema", bullets: ["Prima decisione"])
        ]))
        try await waitUntil { await summarization.requests.count == 2 }
        XCTAssertEqual(controller.phase, .importing("Riassunto 2/3…"))
        XCTAssertEqual(persistence.loadCurrent()?.summarizedCount, 36)
        XCTAssertEqual(persistence.loadCurrent()?.topics.first?.title, "Primo tema")

        await summarization.complete(SummaryPatch(operations: []))
        try await waitUntil { await summarization.requests.count == 3 }
        XCTAssertEqual(controller.phase, .importing("Riassunto 3/3…"))
        XCTAssertEqual(persistence.loadCurrent()?.summarizedCount, 71)
        let requests = await summarization.requests
        XCTAssertEqual(requests.map { $0.lines.count }, [35, 35, 2])
        XCTAssertEqual(requests.flatMap(\.lines).map(\.text), raw.map(\.text))
        XCTAssertEqual(requests.first?.lines.first?.speaker, "Marco")
        XCTAssertEqual(requests[1].topics.map(\.id), ["tema"])

        await summarization.complete(SummaryPatch(operations: []))
        try await waitUntil { controller.phase == .idle }
        XCTAssertEqual(persistence.loadCurrent()?.summarizedCount, 73)
        XCTAssertEqual(persistence.loadCurrent()?.sessionTimeOffsetMs, 77_000)
        XCTAssertEqual(persistence.loadCurrent()?.nextSpeakerNumber, 6)
    }

    @MainActor
    func testCancelImportPreservesTranscriptAndRejectsLatePatch() async throws {
        let persistence = try makePersistence()
        let summarization = MockSummarization()
        let controller = LiveSessionController(
            transcriptionBackend: MockTranscription(fileResponse: [
                RawTranscriptSegment(start: 0, end: 1000, text: "Importato", speaker: "Speaker 1")
            ]),
            summarizationBackend: summarization, persistence: persistence
        )
        controller.importAudioFile(url: URL(fileURLWithPath: "/mock/riunione.wav"))
        try await waitUntil { await summarization.requests.count == 1 }
        controller.cancelImport()
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertFalse(controller.isSummarizing)
        await summarization.complete(SummaryPatch(operations: [
            NoteOperation(action: .add, id: "cancelled", title: "Annullato", bullets: [])
        ]))
        controller.summarizeNow()
        try await waitUntil { await summarization.requests.count == 2 }
        let requests = await summarization.requests
        XCTAssertEqual(requests[1].lines.map(\.text), ["Importato"])
        XCTAssertTrue(requests[1].topics.isEmpty)
        XCTAssertEqual(persistence.loadCurrent()?.summarizedCount, 0)
        await summarization.complete(SummaryPatch(operations: []))
        try await waitUntil { !controller.isSummarizing }
    }

    @MainActor
    func testStopFlushesAudioAndSummarizesBeforeIdleAcrossResumes() async throws {
        let capture = MockAudioCapture()
        let transcription = MockTranscription(responses: [
            [RawTranscriptSegment(start: 0, end: 500, text: "Giovedì.", speaker: "Marco")],
            [RawTranscriptSegment(start: 0, end: 500, text: "In aula 2.", speaker: "Anna")]
        ])
        let summarization = MockSummarization()
        let controller = LiveSessionController(
            transcriptionBackend: transcription, summarizationBackend: summarization, audioCapture: capture,
            persistence: try makePersistence()
        )
        controller.settings.autoSummarize = true
        controller.settings.summaryIntervalSeconds = 3_600
        let frame = Data(repeating: 8, count: 640)

        for take in 1...2 {
            controller.startRecording()
            try await waitUntil { controller.phase == .recording }
            for _ in 0..<30 { capture.send(frame) }
            XCTAssertEqual(controller.audioLevelMonitor.current(), 0.3)
            XCTAssertEqual(controller.audioLevel, 0)
            controller.stopRecording()
            XCTAssertEqual(controller.audioLevelMonitor.current(), 0)
            XCTAssertEqual(controller.phase, .finishing)

            try await waitUntil { await summarization.requests.count == take }
            XCTAssertEqual(controller.phase, .finishing)
            XCTAssertEqual(controller.pendingTranscriptionCount, 0)
            XCTAssertEqual(controller.transcript.count, take)
            await summarization.complete(SummaryPatch(operations: []))
            try await waitUntil { controller.phase == .idle }
        }

        let byteCounts = await transcription.transcribedByteCounts
        XCTAssertEqual(byteCounts, [19_200, 19_200])
        XCTAssertEqual(controller.transcript.map(\.startMs), [0, 600])
        let requests = await summarization.requests
        XCTAssertEqual(requests.map { $0.lines.map(\.text) }, [["Giovedì."], ["In aula 2."]])
    }

    @MainActor
    func testSummaryOnlySendsNewTextAfterAnInFlightMerge() async throws {
        let summarization = MockSummarization()
        let controller = LiveSessionController(
            transcriptionBackend: MockTranscription(), summarizationBackend: summarization,
            persistence: try makePersistence()
        )
        let first = Self.entry("Appuntamento giovedì.")
        controller.transcript = [first]
        controller.renameSpeaker(speakerId: first.speakerId, to: "  Marco Rossi  ")
        controller.summarizeNow()
        controller.summarizeNow()
        try await waitUntil { await summarization.requests.count == 1 }

        controller.transcript[0] = TranscriptEntry(
            id: first.id, startMs: first.startMs, endMs: 3_000, speakerId: first.speakerId,
            defaultSpeakerLabel: first.defaultSpeakerLabel, text: first.text + " In aula 2."
        )
        await summarization.complete(SummaryPatch(operations: [
            NoteOperation(action: .add, id: "riunione", title: "Nuova riunione", bullets: ["Giovedì"])
        ]))
        try await waitUntil { !controller.isSummarizing }

        XCTAssertEqual(controller.recentlyUpdatedTopicIDs, ["riunione"])
        XCTAssertNotNil(controller.lastSummaryAt)
        controller.summarizeNow()
        try await waitUntil { await summarization.requests.count == 2 }
        let requests = await summarization.requests
        XCTAssertEqual(requests[0].lines.map(\.speaker), ["Marco Rossi"])
        XCTAssertEqual(requests[0].lines.map(\.text), [first.text])
        XCTAssertEqual(requests[1].lines.map(\.text), ["In aula 2."])
        XCTAssertEqual(requests[1].topics.map(\.id), ["riunione"])

        await summarization.complete(SummaryPatch(operations: []))
        try await waitUntil { !controller.isSummarizing }
        controller.summarizeNow()
        XCTAssertFalse(controller.isSummarizing)
    }

    @MainActor
    func testFailedSummaryCanBeRetriedAndClearDiscardsInFlightPatch() async throws {
        let summarization = MockSummarization()
        let controller = LiveSessionController(
            transcriptionBackend: MockTranscription(), summarizationBackend: summarization,
            persistence: try makePersistence()
        )
        controller.transcript = [Self.entry("Decisione confermata.")]
        controller.renameSpeaker(speakerId: "speaker-1", to: "Marco")
        controller.summarizeNow()
        try await waitUntil { await summarization.requests.count == 1 }
        await summarization.fail()
        try await waitUntil { !controller.isSummarizing }
        XCTAssertNotNil(controller.lastError)

        controller.summarizeNow()
        try await waitUntil { await summarization.requests.count == 2 }
        let requests = await summarization.requests
        XCTAssertEqual(requests[1].lines, requests[0].lines)

        controller.clearSession()
        await summarization.complete(SummaryPatch(operations: [
            NoteOperation(action: .add, id: "stale", title: "Sessione precedente", bullets: ["Decisione"])
        ]))
        controller.transcript = [Self.entry("Nuova sessione.")]
        try await waitUntil {
            controller.summarizeNow()
            return await summarization.requests.count == 3
        }
        let newRequests = await summarization.requests
        XCTAssertEqual(newRequests[2].lines.map(\.text), ["Nuova sessione."])
        XCTAssertEqual(newRequests[2].lines.map(\.speaker), ["Speaker 1"])
        XCTAssertTrue(newRequests[2].topics.isEmpty)
        XCTAssertTrue(controller.recentlyUpdatedTopicIDs.isEmpty)
        XCTAssertNil(controller.lastError)
        XCTAssertNil(controller.lastSummaryAt)
        XCTAssertEqual(controller.phase, .idle)
        await summarization.complete(SummaryPatch(operations: []))
        try await waitUntil { !controller.isSummarizing }
    }

    private static func entry(_ text: String) -> TranscriptEntry {
        TranscriptEntry(
            startMs: 1_000, endMs: 2_000, speakerId: "speaker-1",
            defaultSpeakerLabel: "Speaker 1", text: text
        )
    }

    @MainActor
    func testRecordingWithoutConfiguredSummarizerOrAudioSaving() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let persistence = SessionPersistence(baseDirectory: directory)
        defer {
            _ = persistence.loadCurrent()
            try? FileManager.default.removeItem(at: directory)
        }
        let capture = MockAudioCapture()
        let voiceprint = SpeakerVoiceprint(
            speakerId: "speaker-1", defaultLabel: "Speaker 1", embedding: [1], durationSeconds: 2
        )
        let transcription = MockTranscription(responses: [[
            RawTranscriptSegment(start: 0, end: 900, text: "Bonjour.", speaker: "Speaker 1", speakerId: "speaker-1")
        ]], voiceprints: [voiceprint])
        let summarizer = MockSummarization(configured: false)
        let controller = LiveSessionController(
            transcriptionBackend: transcription, summarizationBackend: summarizer, audioCapture: capture,
            persistence: persistence, audioRecorder: SessionAudioRecorder(baseDirectory: directory)
        )
        controller.settings.transcriptionLanguageCode = "fr"
        XCTAssertFalse(controller.settings.saveAudioRecording)
        controller.startRecording()
        try await waitUntil { controller.phase == .recording }
        let frame = Data(repeating: 8, count: 640)
        for _ in 0..<70 { capture.send(frame) }
        controller.stopRecording()
        try await waitUntil { controller.phase == .idle }

        XCTAssertNil(controller.lastError)
        XCTAssertEqual(controller.transcript.map(\.text), ["Bonjour."])
        XCTAssertNil(controller.savedAudioURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Recordings").path))
        let requests = await summarizer.requests
        let languages = await transcription.transcribedLanguages
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(languages, ["fr"])
        controller.persistNowSync()
        let snapshot = try XCTUnwrap(persistence.loadCurrent())
        XCTAssertEqual(snapshot.speakerVoiceprints, [voiceprint])
        XCTAssertNil(snapshot.savedAudioPath)
    }

    @MainActor
    func testOptInAudioIsPersistedAndDeletionClearsTheSessionPath() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let persistence = SessionPersistence(baseDirectory: directory)
        defer {
            _ = persistence.loadCurrent()
            try? FileManager.default.removeItem(at: directory)
        }
        let capture = MockAudioCapture()
        let controller = LiveSessionController(
            transcriptionBackend: MockTranscription(), summarizationBackend: MockSummarization(configured: false),
            audioCapture: capture, persistence: persistence, audioRecorder: SessionAudioRecorder(baseDirectory: directory)
        )
        controller.settings.saveAudioRecording = true
        controller.startRecording()
        try await waitUntil { controller.phase == .recording }
        let frame = Data(repeating: 8, count: 640)
        for _ in 0..<30 { capture.send(frame) }
        controller.stopRecording()
        try await waitUntil { controller.phase == .idle }

        let saved = try XCTUnwrap(controller.savedAudioURL)
        XCTAssertEqual(saved.pathExtension, "m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertEqual(persistence.loadCurrent()?.savedAudioPath, saved.path)
        controller.deleteSavedAudio()
        XCTAssertNil(controller.savedAudioURL)
        XCTAssertNil(persistence.loadCurrent()?.savedAudioPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
    }

    @MainActor
    func testRecordingWithMissingNativeModelOpensSetup() async throws {
        let controller = LiveSessionController(
            transcriptionBackend: MockTranscription(modelInstalled: false),
            summarizationBackend: MockSummarization(),
            audioCapture: MockAudioCapture(), persistence: try makePersistence()
        )
        controller.startRecording()
        try await waitUntil { controller.showSetupSheet }
        XCTAssertEqual(controller.dependencyStates[.parakeetV3], .notInstalled)
        XCTAssertEqual(controller.phase, .error(try XCTUnwrap(controller.lastError)))
        XCTAssertFalse(controller.isActiveEngineReady)
    }

    @MainActor
    func testVoiceprintRestoreAndClear() async throws {
        let persistence = try makePersistence()
        let voiceprint = SpeakerVoiceprint(
            speakerId: "speaker-3", defaultLabel: "Speaker 3", embedding: [1], durationSeconds: 4
        )
        persistence.saveCurrentSync(PersistedSession(
            transcript: [Self.entry("Earlier.")], topics: [], speakerCustomNames: [:],
            summarizedCount: 0, summarizedTail: nil, sessionTimeOffsetMs: 1_000,
            elapsedSeconds: 1, nextSpeakerNumber: 4, speakerVoiceprints: [voiceprint]
        ))
        let transcription = MockTranscription()
        let controller = LiveSessionController(
            transcriptionBackend: transcription, summarizationBackend: MockSummarization(configured: false),
            audioCapture: MockAudioCapture(), persistence: persistence
        )
        controller.prepareOnLaunch()
        try await waitUntil { await transcription.restoredVoiceprints == [[voiceprint]] }
        controller.clearSession()
        try await waitUntil { await transcription.resetSpeakerCount == 1 }
        XCTAssertTrue(controller.transcript.isEmpty)
        XCTAssertNil(controller.savedAudioURL)
        let exported = await transcription.exportVoiceprints()
        XCTAssertTrue(exported.isEmpty)
        let archived = try XCTUnwrap(persistence.listArchivedSessions().first)
        controller.restoreArchivedSession(archived)
        try await waitUntil { await transcription.restoredVoiceprints == [[voiceprint], [voiceprint]] }
    }

    private func makePersistence() throws -> SessionPersistence {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        let persistence = SessionPersistence(baseDirectory: directory)
        addTeardownBlock {
            _ = persistence.loadCurrent()
            try FileManager.default.removeItem(at: directory)
        }
        return persistence
    }

    @MainActor
    private func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(await condition()) {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for the session")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private actor MockTranscription: TranscriptionBackend {
    private let responses: [[RawTranscriptSegment]]
    private let fileResponse: [RawTranscriptSegment]
    private(set) var importedURL: URL?
    private(set) var importedLanguage: String?
    private(set) var warmupLanguages: [String] = []
    private(set) var transcribedByteCounts: [Int] = []
    private(set) var transcribedLanguages: [String] = []
    private(set) var restoredVoiceprints: [[SpeakerVoiceprint]] = []
    private(set) var resetSpeakerCount = 0
    private var voiceprints: [SpeakerVoiceprint]
    private let modelInstalled: Bool

    init(
        responses: [[RawTranscriptSegment]] = [], fileResponse: [RawTranscriptSegment] = [],
        voiceprints: [SpeakerVoiceprint] = [], modelInstalled: Bool = true
    ) {
        self.responses = responses
        self.fileResponse = fileResponse
        self.voiceprints = voiceprints
        self.modelInstalled = modelInstalled
    }

    func exportVoiceprints() async -> [SpeakerVoiceprint] { voiceprints }

    func restoreVoiceprints(_ voiceprints: [SpeakerVoiceprint]) async {
        restoredVoiceprints.append(voiceprints)
        self.voiceprints = voiceprints
    }

    func resetSpeakerState() async {
        resetSpeakerCount += 1
        voiceprints.removeAll()
    }

    func transcribeFile(at fileURL: URL, language: String) async throws -> [RawTranscriptSegment] {
        importedURL = fileURL
        importedLanguage = language
        return fileResponse
    }

    func checkAvailability() async throws -> String {
        guard modelInstalled else { throw AppuntiError.modelNotInstalled("Parakeet v3") }
        return "parakeet-v3"
    }
    func warmUp(language: String) async { warmupLanguages.append(language) }

    func transcribe(pcm16Mono16k: Data, language: String) async throws -> [RawTranscriptSegment] {
        let index = transcribedByteCounts.count
        transcribedByteCounts.append(pcm16Mono16k.count)
        transcribedLanguages.append(language)
        return index < responses.count ? responses[index] : []
    }
}

@MainActor
private final class MockAudioCapture: SessionAudioCapture {
    private var onFrame: (@Sendable (Data, Float) -> Void)?

    static func requestMicrophonePermission() async -> Bool { true }

    func start(
        deviceID: UInt32?,
        onPCMFrame: @escaping @Sendable (Data, Float) -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) throws {
        onFrame = onPCMFrame
    }

    func send(_ frame: Data) { onFrame?(frame, 0.3) }
    func stop() { onFrame = nil }
}

private actor MockSummarization: SummarizationBackend {
    struct Request: Sendable {
        let topics: [NoteTopic]
        let lines: [TranscriptInputLine]
        let speakerNames: [String: String]
        let outputLanguage: ResolvedLanguage
    }

    private(set) var requests: [Request] = []
    private var result: CheckedContinuation<SummaryPatch, Error>?

    private let configured: Bool

    init(configured: Bool = true) { self.configured = configured }

    nonisolated func checkAvailability() throws -> URL {
        guard configured else { throw AppuntiError.codexNotFound }
        return URL(fileURLWithPath: "/mock/codex")
    }

    func summarize(
        currentTopics: [NoteTopic], newLines: [TranscriptInputLine], speakerNames: [String: String],
        outputLanguage: ResolvedLanguage, model: CodexModelOption
    ) async throws -> SummaryPatch {
        requests.append(Request(topics: currentTopics, lines: newLines, speakerNames: speakerNames, outputLanguage: outputLanguage))
        return try await withCheckedThrowingContinuation { result = $0 }
    }

    func complete(_ patch: SummaryPatch) {
        let pending = result
        result = nil
        pending?.resume(returning: patch)
    }

    func fail() {
        let pending = result
        result = nil
        pending?.resume(throwing: AppuntiError.summarizationFailed("mock"))
    }
}
