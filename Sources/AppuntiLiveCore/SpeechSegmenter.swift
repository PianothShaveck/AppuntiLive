import Foundation

public final class SpeechSegmenter: @unchecked Sendable {
    private static let frameBytes = 640
    private static let preRollFrames = 15
    private static let onsetFrames = 4

    private struct Frame {
        let index: Int
        let pcm: Data
    }

    private struct Recording {
        var frames: [Frame]
        let speechStart: Int
        let utteranceStart: Int
        var voicedFrames: Int
        var silentFrames = 0
    }

    private let lock = NSLock()
    private let maxFrames: Int
    private let overlapFrames: Int
    private let historyCapacity: Int
    private var history = [Frame]()
    private var historyHead = 0
    private var recording: Recording?
    private var nextIndex = 0
    private var previousEnd: Int?
    private var onsetCount = 0
    private var noise = 20.0

    public init(maxSegmentSeconds: Int = 35, overlapSeconds: Int = 10) {
        maxFrames = max(1, min(maxSegmentSeconds, Int.max / 50)) * 50
        overlapFrames = max(0, min(overlapSeconds, (Int.max - Self.onsetFrames) / 50)) * 50
        historyCapacity = max(Self.preRollFrames, overlapFrames) + Self.onsetFrames
    }

    public func append(pcm20msFrame: Data) -> AudioSegment? {
        guard pcm20msFrame.count == Self.frameBytes else { return nil }

        return lock.withLock {
            let frame = Frame(index: nextIndex, pcm: pcm20msFrame)
            nextIndex += 1
            remember(frame)

            let rms = Self.rms(of: pcm20msFrame)
            let voiced = rms >= max(120, noise * 2.6)

            if recording != nil {
                recording?.frames.append(frame)
                if voiced {
                    recording?.voicedFrames += 1
                    recording?.silentFrames = 0
                } else {
                    recording?.silentFrames += 1
                }
            } else {
                if !voiced {
                    noise = min(600, max(20, noise * 0.98 + rms * 0.02))
                }
                onsetCount = voiced ? onsetCount + 1 : 0
                guard onsetCount == Self.onsetFrames else { return nil }

                let speechStart = nextIndex - Self.onsetFrames
                var windowStart = max(0, speechStart - Self.preRollFrames)
                if let previousEnd, previousEnd > speechStart - overlapFrames {
                    windowStart = min(windowStart, max(0, speechStart - overlapFrames))
                }
                recording = Recording(
                    frames: recentFrames(nextIndex - windowStart),
                    speechStart: speechStart,
                    utteranceStart: speechStart,
                    voicedFrames: onsetCount
                )
                onsetCount = 0
            }

            guard let recording else { return nil }
            let length = nextIndex - recording.speechStart
            let utteranceLength = nextIndex - recording.utteranceStart - recording.silentFrames
            let silenceLimit = utteranceLength >= 400 ? 38 : 65
            if recording.silentFrames >= silenceLimit {
                return emit(minimumVoicedFrames: 1)
            }
            if length >= maxFrames {
                let segment = emit(minimumVoicedFrames: 1)
                // A hard split during trailing silence must preserve the ongoing silence timer.
                self.recording = Recording(
                    frames: recentFrames(overlapFrames),
                    speechStart: nextIndex,
                    utteranceStart: recording.utteranceStart,
                    voicedFrames: 0,
                    silentFrames: recording.silentFrames
                )
                return segment
            }
            return nil
        }
    }

    public func flush() -> AudioSegment? {
        lock.withLock { emit(minimumVoicedFrames: Self.onsetFrames) }
    }

    public func reset() {
        lock.withLock {
            history.removeAll()
            historyHead = 0
            recording = nil
            nextIndex = 0
            previousEnd = nil
            onsetCount = 0
            noise = 20
        }
    }

    private func remember(_ frame: Frame) {
        if history.count < historyCapacity {
            history.append(frame)
        } else {
            history[historyHead] = frame
            historyHead = (historyHead + 1) % historyCapacity
        }
    }

    private func recentFrames(_ count: Int) -> [Frame] {
        let first = max(0, history.count - count)
        return (first..<history.count).map { history[(historyHead + $0) % history.count] }
    }

    private func emit(minimumVoicedFrames: Int) -> AudioSegment? {
        defer {
            recording = nil
            onsetCount = 0
        }
        guard let recording, recording.voicedFrames >= minimumVoicedFrames,
              let firstFrame = recording.frames.first else { return nil }

        var pcm = Data(capacity: recording.frames.count * Self.frameBytes)
        for frame in recording.frames {
            pcm.append(frame.pcm)
        }
        previousEnd = nextIndex
        return AudioSegment(
            windowStartMs: firstFrame.index * 20,
            newSpeechStartMs: recording.speechStart * 20,
            endMs: nextIndex * 20,
            pcm16Mono16k: pcm
        )
    }

    private static func rms(of frame: Data) -> Double {
        frame.withUnsafeBytes { bytes in
            var squares = 0.0
            for offset in stride(from: 0, to: bytes.count, by: 2) {
                let sample = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)))
                squares += sample * sample
            }
            return (squares / Double(bytes.count / 2)).squareRoot()
        }
    }
}
