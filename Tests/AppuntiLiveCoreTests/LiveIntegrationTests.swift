import Foundation
import XCTest
@testable import AppuntiLiveCore

final class LiveIntegrationTests: XCTestCase {
    private func requireLiveTests() throws {
        if ProcessInfo.processInfo.environment["APPUNTI_RUN_LIVE_TESTS"] != "1" {
            throw XCTSkip("Set APPUNTI_RUN_LIVE_TESTS=1 to run live CoreAudio, MacWhisper, and Codex tests.")
        }
    }

    func testLiveAUHALCaptureOnBlackHoleDevicesWithoutChangingDefault() throws {
        try requireLiveTests()

        let beforeDefault = AudioDeviceManager.defaultInputDeviceID()
        let devices = AudioDeviceManager.listInputDevices()
        XCTAssertFalse(devices.isEmpty, "Expected at least one CoreAudio input device.")

        let targets = devices.filter { $0.name.localizedCaseInsensitiveContains("BlackHole") }
        XCTAssertFalse(targets.isEmpty, "Expected BlackHole input device to be installed.")

        final class CaptureProbe: @unchecked Sendable {
            private let lock = NSLock()
            private var frameCount = 0
            private var invalidFrameSize = false
            private var capturedError: Error?

            func recordFrame(count: Int, level: Float) {
                lock.withLock {
                    frameCount += 1
                    if count != 640 || !level.isFinite {
                        invalidFrameSize = true
                    }
                }
            }

            func recordError(_ error: Error) {
                lock.withLock { capturedError = error }
            }

            func snapshot() -> (Int, Bool, Error?) {
                lock.withLock { (frameCount, invalidFrameSize, capturedError) }
            }
        }

        for device in targets {
            let engine = AudioCaptureEngine()
            let probe = CaptureProbe()

            try engine.start(
                deviceID: device.id,
                onPCMFrame: { data, level in
                    probe.recordFrame(count: data.count, level: level)
                },
                onError: { error in
                    probe.recordError(error)
                }
            )

            Thread.sleep(forTimeInterval: 0.6)
            engine.stop()

            let snapshot = probe.snapshot()
            XCTAssertNil(snapshot.2, "Unexpected capture error on \(device.name): \(String(describing: snapshot.2))")
            XCTAssertFalse(snapshot.1, "Invalid PCM frame size or level on \(device.name)")
            XCTAssertGreaterThanOrEqual(snapshot.0, 15, "Expected continuous 20ms PCM frames on \(device.name), got \(snapshot.0)")
        }

        XCTAssertEqual(AudioDeviceManager.defaultInputDeviceID(), beforeDefault, "Default input device must remain unchanged.")
    }

    func testLiveParakeetAndCodexIncrementalPipeline() async throws {
        try requireLiveTests()

        // 1. Synthesize a two-speaker Italian conversation into 16kHz mono PCM
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppuntiLive-E2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let aiff1 = tmpDir.appendingPathComponent("v1.aiff")
        let aiff2 = tmpDir.appendingPathComponent("v2.aiff")
        let pcmFile = tmpDir.appendingPathComponent("conv.pcm")

        try runHelper("/usr/bin/say", [
            "-v", "Alice",
            "Buongiorno, la riunione di progetto è prevista alle quindici.",
            "-o", aiff1.path
        ])
        try runHelper("/usr/bin/say", [
            "-v", "Grandpa (Italiano (Italia))",
            "No, spostiamo la riunione alle sedici e ricordiamoci di inviare il documento entro mercoledì.",
            "-o", aiff2.path
        ])
        try runHelper("/opt/homebrew/bin/ffmpeg", [
            "-y", "-hide_banner", "-loglevel", "error",
            "-i", aiff1.path, "-i", aiff2.path,
            "-filter_complex",
            "[0:a]aresample=16000,aformat=channel_layouts=mono[a0];aevalsrc=0:d=0.9:s=16000[sil];[1:a]aresample=16000,aformat=channel_layouts=mono[a1];[a0][sil][a1]concat=n=3:v=0:a=1[out]",
            "-map", "[out]", "-f", "s16le", "-acodec", "pcm_s16le", pcmFile.path
        ])

        let pcmData = try Data(contentsOf: pcmFile)
        XCTAssertGreaterThan(pcmData.count, 32_000)

        // 2. Transcribe with real MacWhisper CLI + Parakeet v3 + speakers
        let mwClient = MacWhisperClient()
        let modelID = try await mwClient.checkAvailability()
        XCTAssertTrue(modelID.localizedCaseInsensitiveContains("parakeet"))

        let rawSegments = try await mwClient.transcribe(pcm16Mono16k: pcmData, language: "it")
        XCTAssertFalse(rawSegments.isEmpty, "Expected Parakeet v3 to return transcript segments.")

        let reconciler = SpeakerReconciler()
        let entries = reconciler.reconcile(rawSegments: rawSegments, windowStartMs: 0, newSpeechStartMs: 0)
        XCTAssertGreaterThanOrEqual(entries.count, 2, "Expected at least 2 diarized speaker turns, got: \(entries)")
        let distinctSpeakers = Set(entries.map(\.speakerId))
        XCTAssertGreaterThanOrEqual(distinctSpeakers.count, 2, "Expected 2 distinct speakers, got: \(distinctSpeakers)")

        // 3. Summarize via real Codex CLI (gpt-6-luna): turn 1 adds note, turn 2 updates/adds note
        let codex = CodexSummarizer()
        _ = try codex.checkAvailability()

        var store = NoteStore()
        let firstLine = [
            TranscriptInputLine(
                speaker: entries[0].defaultSpeakerLabel,
                timestamp: entries[0].formattedTimestamp,
                text: entries[0].text
            )
        ]
        let patch1 = try await codex.summarize(currentTopics: store.topics, newLines: firstLine, speakerNames: [:], model: .gpt6Luna)
        let changed1 = store.apply(patch1)
        XCTAssertFalse(store.topics.isEmpty, "Expected Codex to add at least one topic note.")
        XCTAssertFalse(changed1.isEmpty)

        let secondLines = entries.dropFirst().map {
            TranscriptInputLine(speaker: $0.defaultSpeakerLabel, timestamp: $0.formattedTimestamp, text: $0.text)
        }
        let patch2 = try await codex.summarize(currentTopics: store.topics, newLines: secondLines, speakerNames: [:], model: .gpt6Luna)
        let changed2 = store.apply(patch2)
        XCTAssertFalse(changed2.isEmpty, "Expected Codex to update or add notes on second turn.")

        let combinedText = store.topics.map { ($0.title + " " + $0.bullets.joined(separator: " ")).lowercased() }.joined(separator: " ")
        XCTAssertTrue(combinedText.contains("16") || combinedText.contains("sedici"), "Expected updated time 16:00 in notes: \(store.topics)")
    }

    private func runHelper(_ executable: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(executable) exited with \(process.terminationStatus)")
    }
}
