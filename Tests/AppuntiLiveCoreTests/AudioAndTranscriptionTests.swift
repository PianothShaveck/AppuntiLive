import Foundation
import XCTest
@testable import AppuntiLiveCore

final class AudioAndTranscriptionTests: XCTestCase {
    func testWAVHeaderAndPayload() {
        let pcm = Data([0, 0, 0xff, 0x7f])
        let wav = MacWhisperClient.encodeWAV(pcm16Mono16k: pcm)
        XCTAssertEqual(wav.count, 48)
        XCTAssertEqual(Array(wav[0..<12]), Array("RIFF".utf8) + [40, 0, 0, 0] + Array("WAVE".utf8))
        XCTAssertEqual(Array(wav[12..<24]), Array("fmt ".utf8) + [16, 0, 0, 0, 1, 0, 1, 0])
        XCTAssertEqual(Array(wav[24..<36]), [0x80, 0x3e, 0, 0, 0, 0x7d, 0, 0, 2, 0, 16, 0])
        XCTAssertEqual(Array(wav[36..<44]), Array("data".utf8) + [4, 0, 0, 0])
        XCTAssertEqual(Data(wav.dropFirst(44)), pcm)
    }

    func testSegmenterPreRollAndShortUtteranceSilence() throws {
        let segmenter = SpeechSegmenter()
        let silence = frame(0)
        let voice = frame(2_000)
        for _ in 0..<20 { XCTAssertNil(segmenter.append(pcm20msFrame: silence)) }
        for _ in 0..<3 { XCTAssertNil(segmenter.append(pcm20msFrame: voice)) }
        XCTAssertNil(segmenter.flush())
        for _ in 0..<5 { XCTAssertNil(segmenter.append(pcm20msFrame: silence)) }
        for _ in 0..<4 { XCTAssertNil(segmenter.append(pcm20msFrame: voice)) }
        for _ in 0..<64 { XCTAssertNil(segmenter.append(pcm20msFrame: silence)) }

        let segment = try XCTUnwrap(segmenter.append(pcm20msFrame: silence))
        XCTAssertEqual(segment.windowStartMs, 260)
        XCTAssertEqual(segment.newSpeechStartMs, 560)
        XCTAssertEqual(segment.endMs, 1_940)
        XCTAssertEqual(segment.pcm16Mono16k.count, 84 * 640)
        XCTAssertEqual(Data(segment.pcm16Mono16k[(15 * 640)..<(16 * 640)]), voice)
    }

    func testSegmenterLongUtteranceUsesShorterSilence() throws {
        let segmenter = SpeechSegmenter()
        for _ in 0..<400 { XCTAssertNil(segmenter.append(pcm20msFrame: frame(2_000))) }
        for _ in 0..<37 { XCTAssertNil(segmenter.append(pcm20msFrame: frame(0))) }
        let segment = try XCTUnwrap(segmenter.append(pcm20msFrame: frame(0)))
        XCTAssertEqual(segment.endMs, 8_760)
        XCTAssertEqual(segment.pcm16Mono16k.count, 438 * 640)
    }

    func testSegmenterHardSplitContinuesWithExactOverlap() throws {
        let segmenter = SpeechSegmenter(maxSegmentSeconds: 2, overlapSeconds: 1)
        let voice = frame(2_000)
        for _ in 0..<99 { XCTAssertNil(segmenter.append(pcm20msFrame: voice)) }
        let first = try XCTUnwrap(segmenter.append(pcm20msFrame: voice))
        for _ in 0..<4 { XCTAssertNil(segmenter.append(pcm20msFrame: voice)) }
        let second = try XCTUnwrap(segmenter.flush())

        XCTAssertEqual(first.endMs, 2_000)
        XCTAssertEqual(second.windowStartMs, 1_000)
        XCTAssertEqual(second.newSpeechStartMs, first.endMs)
        XCTAssertEqual(second.endMs, 2_080)
        XCTAssertEqual(second.pcm16Mono16k.prefix(50 * 640), first.pcm16Mono16k.suffix(50 * 640))
        XCTAssertEqual(second.pcm16Mono16k.count, 54 * 640)
    }

    func testSegmenterDropsContextAcrossLongIdleGap() throws {
        let segmenter = SpeechSegmenter()
        let voice = frame(2_000)
        let silence = frame(0)
        for _ in 0..<4 { XCTAssertNil(segmenter.append(pcm20msFrame: voice)) }
        XCTAssertEqual(segmenter.flush()?.endMs, 80)
        for _ in 0..<501 { XCTAssertNil(segmenter.append(pcm20msFrame: silence)) }
        for _ in 0..<4 { XCTAssertNil(segmenter.append(pcm20msFrame: voice)) }

        let segment = try XCTUnwrap(segmenter.flush())
        XCTAssertEqual(segment.newSpeechStartMs, 10_100)
        XCTAssertEqual(segment.windowStartMs, 9_800)
        XCTAssertEqual(segment.pcm16Mono16k.count, 19 * 640)

        segmenter.reset()
        for _ in 0..<4 { XCTAssertNil(segmenter.append(pcm20msFrame: voice)) }
        XCTAssertEqual(segmenter.flush()?.newSpeechStartMs, 0)
    }

    func testSpeakerReconciliationVotesAndTrimsOverlap() {
        let reconciler = SpeakerReconciler()
        let initial = reconciler.reconcile(rawSegments: [
            .init(start: 0, end: 900, text: "First.", speaker: "Speaker 1"),
            .init(start: 1_000, end: 1_760, text: "Second.", speaker: "Speaker 2")
        ], windowStartMs: 0, newSpeechStartMs: 0)
        XCTAssertEqual(initial.map(\.speakerId), ["speaker-1", "speaker-2"])

        let next = reconciler.reconcile(rawSegments: [
            .init(start: 0, end: 400, text: "First again.", speaker: "SPEAKER_01"),
            .init(start: 500, end: 1_500, text: "Second again, yes!", speaker: "SPEAKER_00", words: [
                .init(start: 500, end: 700, text: "Second"),
                .init(start: 780, end: 910, text: " again"),
                .init(start: 1_210, end: 1_390, text: " yes"),
                .init(start: 1_395, end: 1_400, text: "!")
            ]),
            .init(start: 1_600, end: 1_800, text: "More.", speaker: "SPEAKER_00"),
            .init(start: 1_900, end: 2_100, text: "New.", speaker: "SPEAKER_01")
        ], windowStartMs: 500, newSpeechStartMs: 1_760)

        XCTAssertEqual(next.map(\.speakerId), ["speaker-2", "speaker-1"])
        XCTAssertEqual(next.map(\.text), ["yes! More.", "New."])
        XCTAssertEqual(next.first?.startMs, 1_760)
        XCTAssertEqual(next.first?.endMs, 2_300)
    }

    func testUnlabeledSpeakerUsesOverlapBeforeLastSpeakerAndPreservesVoiceprints() {
        let reconciler = SpeakerReconciler()
        let named = reconciler.reconcile(rawSegments: [
            .init(start: 0, end: 2_000, text: "Named.", speaker: " Marco "),
            .init(start: 2_000, end: 2_500, text: "Other.", speaker: "Speaker 1")
        ], windowStartMs: 0, newSpeechStartMs: 0)
        XCTAssertEqual(named.first?.speakerId, "named:Marco")
        XCTAssertEqual(named.first?.defaultSpeakerLabel, "Marco")

        let continued = reconciler.reconcile(rawSegments: [
            .init(start: 0, end: 2_000, text: "Mostly overlap."),
            .init(start: 1_950, end: 1_990, text: "Entirely overlap."),
            .init(start: 1_800, end: 2_700, text: "Mostly new."),
        ], windowStartMs: 500, newSpeechStartMs: 2_500)
        XCTAssertEqual(continued.map(\.speakerId), ["named:Marco"])
        XCTAssertEqual(continued.map(\.text), ["Mostly new."])
        XCTAssertEqual(continued.first?.startMs, 2_500)

        let noOverlap = [RawTranscriptSegment(start: 0, end: 600, text: "Next.")]
        XCTAssertEqual(reconciler.reconcile(rawSegments: noOverlap, windowStartMs: 4_000, newSpeechStartMs: 4_000).first?.speakerId, "named:Marco")
        XCTAssertEqual(reconciler.reconcile(rawSegments: noOverlap, windowStartMs: 20_000, newSpeechStartMs: 20_000).first?.speakerId, "speaker-1")
    }

    func testRawResponseDecodesMissingAndNamedSpeakers() throws {
        let json = Data("""
        {
          "text": "Good morning.",
          "segments": [
            {"id":"abc","start":0,"end":300,"text":"Good","words":[{"start":10,"end":290,"text":"Good"}]},
            {"start":300,"end":800,"text":"morning.","speaker":"Marco","words":null}
          ]
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(RawTranscriptResponse.self, from: json)
        XCTAssertEqual(decoded.text, "Good morning.")
        XCTAssertNil(decoded.segments[0].speaker)
        XCTAssertEqual(decoded.segments[0].words, [.init(start: 10, end: 290, text: "Good")])
        XCTAssertEqual(decoded.segments[1].speaker, "Marco")
        XCTAssertNil(decoded.segments[1].words)
    }

    @MainActor
    func testCLIModelSelectionPipeDrainingAndWAVCleanup() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let executable = directory.appendingPathComponent("mw")
        try """
        #!/bin/sh
        if [ "$1 $2" = "models list" ]; then
            echo "▸ whisperkit:large-v3  Large v3  3 GB"
            echo "  parakeet:multilingual  Parakeet multilingual"
            echo "  parakeet-pro:nvidia_parakeet-v3_test  Parakeet v3  494 MB"
            exit 0
        fi
        [ "$#" = 9 ] && [ "$1 $2 $3 $4 $5 $6 $7 $8" = "transcribe --model parakeet-pro:nvidia_parakeet-v3_test --language it --speakers --format json" ] || exit 1
        [ -f "$9" ] || exit 2
        echo "$9" > "$0.wav-location"
        /usr/bin/yes diagnostic | /usr/bin/head -c 262144 >&2
        /usr/bin/yes "{loading}" | /usr/bin/head -c 262144
        echo '{"segments":[{"start":0,"end":200,"text":"Ciao"}]}'
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let client = MacWhisperClient(mwPath: executable.path)
        await client.configure(preferredModelID: " WHISPERKIT:LARGE-V3 ")
        let selected = try await client.checkAvailability()
        XCTAssertEqual(selected, "whisperkit:large-v3")
        await client.configure(preferredModelID: "  ")
        let segments = try await client.transcribe(pcm16Mono16k: frame(0), language: "it")
        XCTAssertEqual(segments.map(\.text), ["Ciao"])
        let wavLocation = try String(contentsOf: directory.appendingPathComponent("mw.wav-location"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        XCTAssertFalse(FileManager.default.fileExists(atPath: URL(fileURLWithPath: wavLocation).deletingLastPathComponent().path))

        let file = directory.appendingPathComponent("Audio riunione.wav")
        try MacWhisperClient.encodeWAV(pcm16Mono16k: frame(0)).write(to: file)
        let imported = try await client.transcribeFile(at: file, language: "it")
        XCTAssertEqual(imported, segments)
        let importedPath = try String(contentsOf: directory.appendingPathComponent("mw.wav-location"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        XCTAssertEqual(importedPath, file.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        do {
            _ = try await client.transcribeFile(at: directory.appendingPathComponent("missing.wav"), language: "it")
            XCTFail("Expected missing audio file to be rejected")
        } catch AppuntiError.audioImportFailed {
            // The import rejects the path before invoking the CLI.
        }
    }

    func testMacWhisperModelListParsesColumnsDefaultAndLanguageSupport() {
        let models = MacWhisperClient.parseModelsList("""
          ID                                                  NAME                    SIZE
        ▸ whisperkit:openai_whisper-large-v3                  Large v3                3,1 GB
          whisperkit:openai_whisper-large-v3-v20240930_626MB  Large v3 Turbo (626MB)   626 MB
          parakeet-pro:nvidia_parakeet-v3_494MB               Parakeet v3 (494MB)      494 MB
          openai:whisper-1                                    Whisper v1              -
          openai:gpt-4o-transcribe                           GPT-4o Transcribe
          openai:whisper-1                                    Duplicate               -
        """)
        XCTAssertEqual(models, [
            MacWhisperModelOption(
                id: "whisperkit:openai_whisper-large-v3", name: "Large v3", size: "3,1 GB", isDefaultInMacWhisper: true
            ),
            MacWhisperModelOption(
                id: "whisperkit:openai_whisper-large-v3-v20240930_626MB", name: "Large v3 Turbo (626MB)", size: "626 MB"
            ),
            MacWhisperModelOption(
                id: "parakeet-pro:nvidia_parakeet-v3_494MB", name: "Parakeet v3 (494MB)", size: "494 MB"
            ),
            MacWhisperModelOption(id: "openai:whisper-1", name: "Whisper v1", size: "-"),
            MacWhisperModelOption(id: "openai:gpt-4o-transcribe", name: "GPT-4o Transcribe")
        ])
        XCTAssertEqual(models.map(\.isParakeet), [false, false, true, false, false])
        XCTAssertEqual(models.map(\.supportsAllWhisperLanguages), [true, true, false, true, true])
    }

    private func frame(_ sample: Int16) -> Data {
        var value = sample.littleEndian
        let bytes = withUnsafeBytes(of: &value) { Array($0) }
        return Data((0..<320).flatMap { _ in bytes })
    }
}
