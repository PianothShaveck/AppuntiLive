import Foundation
import os

public final class UnifiedSummarizer: SummarizationBackend, Sendable {
    private let settings: OSAllocatedUnfairLock<AppSettings>
    private let codex: CodexSummarizer
    private let cloud: CloudAPISummarizer

    public init(
        settings: AppSettings = AppSettings(), codex: CodexSummarizer = CodexSummarizer(),
        cloud: CloudAPISummarizer = CloudAPISummarizer()
    ) {
        self.settings = OSAllocatedUnfairLock(initialState: settings)
        self.codex = codex
        self.cloud = cloud
    }

    public func updateSettings(_ settings: AppSettings) {
        self.settings.withLock { $0 = settings }
    }

    public func checkAvailability() throws -> URL {
        let snapshot = settings.withLock { $0 }
        switch snapshot.summaryProvider {
        case .codexCLI:
            let executable = try codex.checkAvailability()
            guard codex.hasLocalAuthentication else {
                throw AppuntiError.summarizationFailed("Sign in to Codex CLI in Models & Dependencies.")
            }
            return executable
        case .geminiAPI:
            _ = try apiKey(for: .geminiAPIKey)
            return URL(string: "https://generativelanguage.googleapis.com")!
        case .openAIAPI:
            _ = try apiKey(for: .openAIAPIKey)
            return try CloudAPISummarizer.openAIEndpoint(snapshot.openAIBaseURL)
        }
    }

    public func summarize(
        currentTopics: [NoteTopic], newLines: [TranscriptInputLine], speakerNames: [String: String],
        outputLanguage: ResolvedLanguage, model: CodexModelOption
    ) async throws -> SummaryPatch {
        let snapshot = settings.withLock { $0 }
        switch snapshot.summaryProvider {
        case .codexCLI:
            return try await codex.summarize(
                currentTopics: currentTopics, newLines: newLines, speakerNames: speakerNames,
                outputLanguage: outputLanguage, model: model
            )
        case .geminiAPI, .openAIAPI:
            let key = try apiKey(for: snapshot.summaryProvider == .geminiAPI ? .geminiAPIKey : .openAIAPIKey)
            return try await cloud.summarize(
                currentTopics: currentTopics, newLines: newLines, speakerNames: speakerNames,
                outputLanguage: outputLanguage, settings: snapshot, apiKey: key
            )
        }
    }

    private func apiKey(for key: KeychainStore.Key) throws -> String {
        guard let secret = KeychainStore.load(key) else {
            throw AppuntiError.summarizationFailed("Enter an API key in Settings.")
        }
        return secret
    }
}
