import Foundation
import os

public final class SessionPersistence: Sendable {
    private let queue = DispatchQueue(label: "AppuntiLive.Persistence", qos: .utility)
    private let logger = Logger(subsystem: "AppuntiLive", category: "Persistence")
    private let currentURL: URL
    private let historyURL: URL
    private let settingsURL: URL

    public init(baseDirectory: URL? = nil) {
        let directory = baseDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AppuntiLive", isDirectory: true)
        currentURL = directory.appendingPathComponent("current-session.json")
        historyURL = directory.appendingPathComponent("History", isDirectory: true)
        settingsURL = directory.appendingPathComponent("settings.json")
    }

    public func saveCurrent(_ session: PersistedSession) {
        queue.async { self.save(session, at: self.currentURL) }
    }

    public func saveCurrentSync(_ session: PersistedSession) {
        queue.sync { save(session, at: currentURL) }
    }

    public func loadCurrent() -> PersistedSession? {
        loadSession(at: currentURL)
    }

    public func archiveAndClearCurrent(_ session: PersistedSession) {
        queue.async { self.archive(session) }
    }

    private func archive(_ session: PersistedSession) {
        let files = FileManager.default
        do {
            if !session.isEmpty {
                let timestamp = Int64(Date().timeIntervalSince1970 * 1000)
                let suffix = UUID().uuidString.prefix(8)
                let url = historyURL.appendingPathComponent("session-\(timestamp)-\(suffix).json")
                try write(session, at: url)

                // A restored session keeps its identity. Retain its latest archived snapshot.
                let archives = readHistory()
                let oldVersions = archives.filter {
                    $0.id == session.id && $0.url.lastPathComponent != url.lastPathComponent
                }
                let replaced = Set(oldVersions.map(\.url))
                let excess = archives.filter { !replaced.contains($0.url) }.dropFirst(30)
                for archive in oldVersions + excess {
                    try? files.removeItem(at: archive.url)
                }
            }
            if files.fileExists(atPath: currentURL.path) {
                try files.removeItem(at: currentURL)
            }
        } catch {
            logger.error("Could not archive current session: \(error.localizedDescription, privacy: .private)")
        }
    }

    public func listArchivedSessions() -> [SavedSessionSummary] {
        queue.sync { readHistory() }
    }

    func archivedSessionsSnapshot() async -> [SavedSessionSummary] {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.readHistory()) }
        }
    }

    private func readHistory() -> [SavedSessionSummary] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: historyURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("session-") && $0.pathExtension == "json" }
            .compactMap { url -> SavedSessionSummary? in
                guard let session: PersistedSession = read(at: url) else { return nil }
                let title = session.topics.first?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let snippet = session.transcript.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return SavedSessionSummary(
                    id: session.id, url: url, updatedAt: session.updatedAt,
                    title: !title.isEmpty ? title : !snippet.isEmpty ? String(snippet.prefix(80))
                        : session.createdAt.formatted(date: .abbreviated, time: .shortened),
                    topicCount: session.topics.count, transcriptCount: session.transcript.count
                )
            }
            .sorted {
                if $0.updatedAt == $1.updatedAt {
                    return $0.url.lastPathComponent > $1.url.lastPathComponent
                }
                return $0.updatedAt > $1.updatedAt
            }
    }

    public func loadSession(at url: URL) -> PersistedSession? {
        queue.sync { read(at: url) }
    }

    public func saveSettings(_ settings: AppSettings) {
        queue.async { self.save(settings, at: self.settingsURL) }
    }

    public func loadSettings() -> AppSettings? {
        queue.sync { read(at: settingsURL) }
    }

    private func save<Value: Encodable>(_ value: Value, at url: URL) {
        do {
            try write(value, at: url)
        } catch {
            logger.error("Could not save \(url.lastPathComponent): \(error.localizedDescription, privacy: .private)")
        }
    }

    private func write<Value: Encodable>(_ value: Value, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    private func read<Value: Decodable>(at url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }
}
