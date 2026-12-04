import Foundation

public final class DependencyManager: @unchecked Sendable {
    private let parakeet: FluidParakeetEngine
    private let whisper: WhisperKitEngine
    private let diarizer: VoiceprintDiarizer
    private let codex: CodexSummarizer

    public init(
        parakeet: FluidParakeetEngine = FluidParakeetEngine(), whisper: WhisperKitEngine = WhisperKitEngine(),
        diarizer: VoiceprintDiarizer = VoiceprintDiarizer(), codex: CodexSummarizer = CodexSummarizer()
    ) {
        self.parakeet = parakeet
        self.whisper = whisper
        self.diarizer = diarizer
        self.codex = codex
    }

    public func setCustomDirectory(_ url: URL?, for id: DependencyID) async {
        switch id {
        case .parakeetV3: await parakeet.setCustomDirectory(url)
        case .speakerDiarizer: await diarizer.setCustomDirectory(url)
        case .whisperLargeV3Turbo: await whisper.setCustomDirectory(url)
        case .codexCLI, .blackHole2ch: break
        }
    }

    public func checkAll() async -> [DependencyID: DependencyInstallState] {
        async let parakeetInstalled = parakeet.isModelInstalled()
        async let diarizerInstalled = diarizer.isModelInstalled()
        async let whisperInstalled = whisper.isModelInstalled()
        var result: [DependencyID: DependencyInstallState] = [
            .codexCLI: codexState(),
            .blackHole2ch: Self.blackHoleAvailable() ? .installed(detail: "BlackHole 2ch") : .notInstalled
        ]
        result[.parakeetV3] = await parakeetInstalled ? .installed(detail: "Parakeet v3") : .notInstalled
        result[.speakerDiarizer] = await diarizerInstalled ? .installed(detail: "Speaker diarization") : .notInstalled
        result[.whisperLargeV3Turbo] = await whisperInstalled ? .installed(detail: "WhisperKit") : .notInstalled
        return result
    }

    public func install(
        _ id: DependencyID, onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> DependencyInstallState {
        switch id {
        case .parakeetV3:
            try await parakeet.downloadAndLoad(onProgress: onProgress)
            return .installed(detail: "Parakeet v3")
        case .speakerDiarizer:
            try await diarizer.downloadAndLoad(onProgress: onProgress)
            return .installed(detail: "Speaker diarization")
        case .whisperLargeV3Turbo:
            try await whisper.downloadAndLoad(onProgress: onProgress)
            return .installed(detail: "WhisperKit")
        case .codexCLI:
            if (try? codex.checkAvailability()) != nil { return codexState() }
            onProgress(0, "Installing Codex CLI")
            try await installCodex()
            onProgress(1, "Codex CLI installed")
            return codexState()
        case .blackHole2ch:
            if Self.blackHoleAvailable() { return .installed(detail: "BlackHole 2ch") }
            guard let brew = Self.executable(named: "brew") else {
                throw InstallError("Install BlackHole 2ch from Existential Audio (existential.audio/blackhole).")
            }
            onProgress(0, "Installing BlackHole 2ch")
            try await Self.run(brew, ["install", "blackhole-2ch"])
            let detail = Self.blackHoleAvailable() ? "BlackHole 2ch" : "BlackHole 2ch installed. Restart macOS to finish setup."
            onProgress(1, detail)
            return .installed(detail: detail)
        }
    }

    public func launchCodexLogin() async throws {
        let executable = try codex.checkAvailability()
        try await Self.run(executable, ["login"])
    }

    private func codexState() -> DependencyInstallState {
        guard let executable = try? codex.checkAvailability() else { return .notInstalled }
        guard codex.hasLocalAuthentication else { return .failed("Codex CLI is installed. Sign in to finish setup.") }
        return .installed(detail: executable.path)
    }

    private func installCodex() async throws {
        if let brew = Self.executable(named: "brew") {
            do {
                try await Self.run(brew, ["install", "--cask", "codex"])
                return
            } catch {
                guard let npm = Self.executable(named: "npm") else { throw error }
                try await Self.run(npm, ["install", "-g", "@openai/codex"])
                return
            }
        }
        if let npm = Self.executable(named: "npm") {
            try await Self.run(npm, ["install", "-g", "@openai/codex"])
            return
        }
        throw InstallError("Install with Homebrew (brew install --cask codex) or npm (npm install -g @openai/codex).")
    }

    private static func blackHoleAvailable() -> Bool {
        AudioDeviceManager.listInputDevices().contains {
            $0.name.caseInsensitiveCompare("BlackHole 2ch") == .orderedSame
        }
    }

    private static func executable(named name: String) -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let directories = ["/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init)
        return directories.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func run(_ executable: URL, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result {
                    let process = Process()
                    let output = Pipe()
                    process.executableURL = executable
                    process.arguments = arguments
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = output
                    process.standardError = output
                    var environment = ProcessInfo.processInfo.environment
                    let inheritedPath = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
                    environment["PATH"] = executable.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:" + inheritedPath
                    process.environment = environment
                    try process.run()
                    let diagnostics = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        let message = String(decoding: diagnostics.suffix(4_096), as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        throw InstallError(message.isEmpty ? "\(executable.lastPathComponent) exited with status \(process.terminationStatus)." : message)
                    }
                })
            }
        }
    }

    private struct InstallError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
