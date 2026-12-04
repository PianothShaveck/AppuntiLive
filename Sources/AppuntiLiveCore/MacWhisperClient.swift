import Darwin
import Foundation

public actor MacWhisperClient: TranscriptionBackend {
    private let explicitPath: String?
    private var preferredModelID: String?
    private var cachedModels: [MacWhisperModelOption]?
    private var resolvedModel: String?
    private var lastTranscription: ContinuousClock.Instant?
    private var warmingUp = false

    public init(mwPath: String? = nil) {
        explicitPath = mwPath
    }

    public func configure(preferredModelID: String?) {
        let trimmed = preferredModelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelID = trimmed == "" ? nil : trimmed
        guard modelID != self.preferredModelID else { return }
        self.preferredModelID = modelID
        resolvedModel = nil
        lastTranscription = nil
    }

    public static func parseModelsList(_ listing: String) -> [MacWhisperModelOption] {
        var seen = Set<String>()
        return listing.split(whereSeparator: \.isNewline).compactMap { line in
            let row = line.trimmingCharacters(in: .whitespaces)
            let isDefault = row.hasPrefix("▸")
            let contents = isDefault ? row.dropFirst().trimmingCharacters(in: .whitespaces) : row
            let fields = contents.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let id = fields.first.map(String.init),
                  id.wholeMatch(of: /[\w.-]+:[\w.\/-]+/) != nil,
                  seen.insert(id).inserted else { return nil }
            let columns = fields.dropFirst().first?.split(separator: /[ ]{2,}|\t+/, maxSplits: 1) ?? []
            return MacWhisperModelOption(
                id: id,
                name: columns.first?.trimmingCharacters(in: .whitespaces) ?? id,
                size: columns.dropFirst().first?.trimmingCharacters(in: .whitespaces) ?? "",
                isDefaultInMacWhisper: isDefault
            )
        }
    }

    public func listModels(forceRefresh: Bool = false) async throws -> [MacWhisperModelOption] {
        if !forceRefresh, let cachedModels { return cachedModels }
        let executable = try executableURL()
        let stdout = try await Command(executable: executable, arguments: ["models", "list"]).run(timeout: 30)
        let models = Self.parseModelsList(String(decoding: stdout, as: UTF8.self))
        cachedModels = models
        resolvedModel = nil
        return models
    }

    static func automaticModel(in models: [MacWhisperModelOption]) -> MacWhisperModelOption? {
        models.first { $0.id.lowercased().hasPrefix("parakeet-pro:nvidia_parakeet-v3") }
            ?? models.first {
                let description = "\($0.id) \($0.name)".lowercased()
                return $0.isParakeet && (description.contains("v3") || description.contains("multilingual"))
            }
            ?? models.first(where: \.isDefaultInMacWhisper)
            ?? models.first
    }

    static func model(withID id: String, in models: [MacWhisperModelOption]) -> MacWhisperModelOption? {
        models.first { $0.id == id } ?? models.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }

    public func checkAvailability() async throws -> String {
        if let resolvedModel { return resolvedModel }
        let models = try await listModels()
        guard !models.isEmpty else { throw AppuntiError.parakeetModelNotFound }
        let model: MacWhisperModelOption
        if let preferredModelID {
            guard let preferred = Self.model(withID: preferredModelID, in: models) else {
                throw AppuntiError.modelNotInstalled(preferredModelID)
            }
            model = preferred
        } else {
            guard let automatic = Self.automaticModel(in: models) else { throw AppuntiError.parakeetModelNotFound }
            model = automatic
        }
        resolvedModel = model.id
        return model.id
    }

    public func warmUp(language: String) async {
        guard !warmingUp, !isWarm else { return }
        warmingUp = true
        defer { warmingUp = false }

        // A low-amplitude tone exercises decoding without capturing microphone audio.
        var quietPCM = Data(capacity: 19_200)
        for index in 0..<9_600 {
            var sample = Int16((sin(Double(index) * 2 * .pi * 220 / 16_000) * 8).rounded()).littleEndian
            withUnsafeBytes(of: &sample) { quietPCM.append(contentsOf: $0) }
        }
        _ = try? await transcribe(pcm16Mono16k: quietPCM, language: language)
    }

    public func transcribe(pcm16Mono16k: Data, language: String) async throws -> [RawTranscriptSegment] {
        let model = try await checkAvailability()
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppuntiLive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: directory) }

        let wav = directory.appendingPathComponent("audio.wav")
        try Self.encodeWAV(pcm16Mono16k: pcm16Mono16k).write(to: wav)
        return try await transcribe(at: wav, language: language, model: model, timeout: isWarm ? 60 : 150)
    }

    public func transcribeFile(at fileURL: URL, language: String) async throws -> [RawTranscriptSegment] {
        try Task.checkCancellation()
        var isDirectory: ObjCBool = false
        let files = FileManager.default
        guard fileURL.isFileURL, files.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue, files.isReadableFile(atPath: fileURL.path) else {
            throw AppuntiError.audioImportFailed("Audio file does not exist or is not readable.")
        }
        let model = try await checkAvailability()
        return try await transcribe(at: fileURL, language: language, model: model, timeout: 600)
    }

    private func transcribe(at url: URL, language: String, model: String, timeout: Int) async throws -> [RawTranscriptSegment] {
        try Task.checkCancellation()
        let executable = try executableURL()
        let command = Command(executable: executable, arguments: [
            "transcribe", "--model", model, "--language", language, "--speakers", "--format", "json", url.path
        ])
        let stdout = try await command.run(timeout: timeout)
        try Task.checkCancellation()
        lastTranscription = .now

        let decoder = JSONDecoder()
        for start in stdout.indices where stdout[start] == 0x7B {
            if let response = try? decoder.decode(RawTranscriptResponse.self, from: stdout[start...]) {
                return response.segments
            }
        }
        throw AppuntiError.transcriptionFailed("Invalid JSON response from MacWhisper.")
    }

    public static func encodeWAV(pcm16Mono16k: Data, sampleRate: Int = 16_000) -> Data {
        precondition((1...Int(UInt32.max / 2)).contains(sampleRate))
        precondition(pcm16Mono16k.count <= Int(UInt32.max) - 37)
        let dataSize = UInt32(pcm16Mono16k.count)
        let padding = dataSize % 2
        let rate = UInt32(sampleRate)
        var wav = Data(capacity: 44 + Int(dataSize + padding))
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { wav.append(contentsOf: $0) }
        }

        wav.append(contentsOf: "RIFF".utf8)
        append(36 + dataSize + padding)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(rate)
        append(rate * 2)
        append(UInt16(2))
        append(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        append(dataSize)
        wav.append(pcm16Mono16k)
        if padding != 0 { wav.append(0) }
        return wav
    }

    private var isWarm: Bool {
        guard let lastTranscription else { return false }
        return lastTranscription.duration(to: .now) < .seconds(15 * 60)
    }

    nonisolated func isCLIInstalled() -> Bool {
        (try? executableURL()) != nil
    }

    private nonisolated func executableURL() throws -> URL {
        let paths = [
            explicitPath, "/usr/local/bin/mw", "/Applications/MacWhisper.app/Contents/MacOS/mw",
            "/opt/homebrew/bin/mw"
        ].compactMap { $0 }
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw AppuntiError.macWhisperNotFound
        }
        return URL(fileURLWithPath: path)
    }

    // One queue owns process lifecycle and both pipe streams. DispatchIO drains them
    // concurrently while the termination handler reports exit independently.
    private final class Command: @unchecked Sendable {
        private let queue = DispatchQueue(label: "AppuntiLive.MacWhisper")
        private let process = Process()
        private var continuation: CheckedContinuation<Data, any Error>?
        private var streams = [DispatchIO]()
        private var stdout = Data()
        private var stderr = Data()
        private var finishedStreams = 0
        private var exitStatus: Int32?
        private var timeoutWork: DispatchWorkItem?
        private var cancelled = false

        init(executable: URL, arguments: [String]) {
            process.executableURL = executable
            process.arguments = arguments
        }

        func run(timeout: Int) async throws -> Data {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    queue.async { self.start(timeout: timeout, continuation: continuation) }
                }
            } onCancel: {
                queue.async {
                    self.cancelled = true
                    self.interrupt(with: CancellationError())
                }
            }
        }

        private func start(timeout: Int, continuation: CheckedContinuation<Data, any Error>) {
            guard !cancelled else {
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            process.terminationHandler = { [weak self] process in
                let status = process.terminationStatus
                guard let self else { return }
                self.queue.async {
                    self.exitStatus = status
                    self.finishIfReady()
                }
            }

            do {
                try process.run()
            } catch {
                finish(.failure(AppuntiError.transcriptionFailed(error.localizedDescription)))
                return
            }

            read(output.fileHandleForReading, isStandardOutput: true)
            read(errors.fileHandleForReading, isStandardOutput: false)
            let timeoutWork = DispatchWorkItem { [weak self] in
                self?.interrupt(with: AppuntiError.transcriptionFailed("MacWhisper timed out."))
            }
            self.timeoutWork = timeoutWork
            queue.asyncAfter(deadline: .now() + .seconds(timeout), execute: timeoutWork)
        }

        private func read(_ handle: FileHandle, isStandardOutput: Bool) {
            let stream = DispatchIO(type: .stream, fileDescriptor: handle.fileDescriptor, queue: queue) { _ in
                try? handle.close()
            }
            streams.append(stream)
            stream.read(offset: 0, length: Int.max, queue: queue) { [weak self] done, data, error in
                guard let self, self.continuation != nil else { return }
                if let data, isStandardOutput {
                    self.stdout.append(contentsOf: data)
                } else if let data {
                    self.stderr.append(contentsOf: data)
                }
                if error != 0 {
                    self.interrupt(with: AppuntiError.transcriptionFailed("Could not read MacWhisper output (\(error))."))
                } else if done {
                    self.finishedStreams += 1
                    self.finishIfReady()
                }
            }
        }

        private func finishIfReady() {
            guard let exitStatus, finishedStreams == 2, continuation != nil else { return }
            if exitStatus == 0 {
                finish(.success(stdout))
            } else {
                let message = String(decoding: stderr.isEmpty ? stdout : stderr, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                finish(.failure(AppuntiError.transcriptionFailed(
                    message.isEmpty ? "MacWhisper exited with status \(exitStatus)." : message
                )))
            }
        }

        private func interrupt(with error: any Error) {
            guard continuation != nil else { return }
            if process.isRunning {
                process.terminate()
                queue.asyncAfter(deadline: .now() + .seconds(1)) { [process] in
                    if process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                }
            }
            finish(.failure(error))
        }

        private func finish(_ result: Result<Data, any Error>) {
            timeoutWork?.cancel()
            timeoutWork = nil
            for stream in streams {
                stream.close(flags: .stop)
            }
            streams.removeAll()
            let pending = continuation
            continuation = nil
            pending?.resume(with: result)
        }
    }
}
