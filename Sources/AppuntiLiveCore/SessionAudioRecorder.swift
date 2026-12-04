import AVFoundation
import Foundation

/// Opt-in compressed AAC (.m4a) recorder for live sessions.
/// Never creates any file unless `start(sessionID:)` is explicitly invoked.
public final class SessionAudioRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "AppuntiLive.AudioRecorder", qos: .utility)
    private let recordingsDirectory: URL
    private var audioFile: AVAudioFile?
    private var currentURL: URL?
    private let processingFormat: AVAudioFormat

    public init(baseDirectory: URL? = nil) {
        let base: URL
        if let baseDirectory {
            base = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            base = appSupport.appendingPathComponent("AppuntiLive", isDirectory: true)
        }
        self.recordingsDirectory = base.appendingPathComponent("Recordings", isDirectory: true)
        self.processingFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        )!
    }

    public var activeFileURL: URL? {
        queue.sync { currentURL }
    }

    /// Starts (or appends to a new segment file for) opt-in recording.
    /// Returns the destination `.m4a` URL.
    public func start(sessionID: UUID) throws -> URL {
        try queue.sync {
            closeLocked()
            try FileManager.default.createDirectory(
                at: recordingsDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let shortID = String(sessionID.uuidString.prefix(8)).lowercased()
            let clipID = UUID().uuidString.prefix(8).lowercased()
            let fileURL = recordingsDirectory.appendingPathComponent(
                "recording-\(formatter.string(from: Date()))-\(shortID)-\(clipID).m4a"
            )
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 48_000
            ]
            audioFile = try AVAudioFile(
                forWriting: fileURL,
                settings: settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            currentURL = fileURL
            return fileURL
        }
    }

    /// Appends a 16 kHz mono signed Int16 little-endian PCM frame (e.g. 640 bytes / 20 ms).
    public func append(pcm16Mono16k frame: Data) {
        guard !frame.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, let audioFile = self.audioFile else { return }
            let sampleCount = frame.count / 2
            guard sampleCount > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: self.processingFormat, frameCapacity: AVAudioFrameCount(sampleCount)),
                  let channel = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(sampleCount)
            frame.withUnsafeBytes { raw in
                let scale: Float = 1.0 / 32_768.0
                for idx in 0..<sampleCount {
                    let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: idx * 2, as: Int16.self))
                    channel[idx] = Float(sample) * scale
                }
            }
            try? audioFile.write(from: buffer)
        }
    }

    /// Finalizes the `.m4a` file cleanly and returns its URL (or `nil` if not recording).
    /// If `keepFile == false`, removes the file immediately so zero audio remains on disk.
    @discardableResult
    public func stop(keepFile: Bool = true) -> URL? {
        queue.sync {
            let url = currentURL
            closeLocked()
            if !keepFile, let url {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return url
        }
    }

    public func deleteFile(at url: URL) {
        queue.sync {
            if currentURL == url {
                closeLocked()
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func closeLocked() {
        audioFile = nil
        currentURL = nil
    }
}
