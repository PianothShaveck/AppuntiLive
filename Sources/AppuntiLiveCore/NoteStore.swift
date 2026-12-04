import Foundation

public struct NoteStore: Sendable {
    public private(set) var topics: [NoteTopic]

    public init(topics: [NoteTopic] = []) {
        self.topics = topics
    }

    @discardableResult
    public mutating func apply(_ patch: SummaryPatch, now: Date = Date()) -> Set<String> {
        var changed: Set<String> = []
        for operation in patch.operations {
            let id = operation.id
            if operation.action == .remove {
                topics.removeAll { $0.id == id }
                continue
            }

            let title = Self.normalize(operation.title ?? "")
            let bullets = (operation.bullets ?? []).compactMap { bullet -> String? in
                var clean = Self.normalize(bullet)
                while clean == "-" || clean == "•" || clean == "*" ||
                    clean.hasPrefix("- ") || clean.hasPrefix("• ") || clean.hasPrefix("* ") {
                    clean = Self.normalize(String(clean.dropFirst()))
                }
                return clean.isEmpty ? nil : clean
            }

            let hasID = !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let exact = hasID ? topics.firstIndex { $0.id == id } : nil
            let existing = exact ??
                (operation.action == .update && !title.isEmpty ? topics.firstIndex {
                    Self.normalize($0.title).caseInsensitiveCompare(title) == .orderedSame
                } : nil)

            if let existing {
                if !title.isEmpty { topics[existing].title = title }
                if !bullets.isEmpty { topics[existing].bullets = bullets }
                topics[existing].updatedAt = now
                changed.insert(topics[existing].id)
            } else if operation.action == .add || (!title.isEmpty && !bullets.isEmpty) {
                let topicID = hasID ? id : availableID(for: title)
                topics.append(NoteTopic(id: topicID, title: title, bullets: bullets, updatedAt: now))
                changed.insert(topicID)
            }
        }
        return changed
    }

    public mutating func reset() {
        topics.removeAll()
    }

    public mutating func replaceSpeakerLabel(from oldLabel: String, to newLabel: String) -> Set<String> {
        guard let replace = Self.speakerLabelReplacement(from: oldLabel, to: newLabel) else { return [] }
        let now = Date()
        var changed: Set<String> = []
        for index in topics.indices {
            let title = replace(topics[index].title)
            let bullets = topics[index].bullets.map(replace)
            guard title != topics[index].title || bullets != topics[index].bullets else { continue }
            topics[index].title = title
            topics[index].bullets = bullets
            topics[index].updatedAt = now
            changed.insert(topics[index].id)
        }
        return changed
    }

    static func speakerLabelReplacement(from oldLabel: String, to newLabel: String) -> ((String) -> String)? {
        let old = oldLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty, !new.isEmpty, old != new,
              let regex = try? NSRegularExpression(
                pattern: #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: old) + #"(?![\p{L}\p{N}_])"#,
                options: .caseInsensitive
              ) else { return nil }
        let template = NSRegularExpression.escapedTemplate(for: new)
        return { text in
            regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }
    }

    public static func exportMarkdown(
        topics: [NoteTopic],
        transcript: [TranscriptEntry],
        speakerNames: [String: String],
        date: Date = Date()
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.dateStyle = .long
        formatter.timeStyle = .short

        var lines = ["# AppuntiLive", "", formatter.string(from: date), "", "## Riassunto"]
        for topic in topics {
            lines += ["", "### " + topic.title, ""]
            lines += topic.bullets.map { "- " + $0 }
        }
        lines += ["", "## Trascrizione", ""]
        for entry in transcript {
            let name = speakerNames[entry.speakerId] ?? entry.defaultSpeakerLabel
            lines.append("- [\(entry.formattedTimestamp)] **\(name)**: \(entry.text)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func normalize(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func availableID(for title: String) -> String {
        let slug = title.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .split { !$0.isASCII || (!$0.isLetter && !$0.isNumber) }
            .joined(separator: "-")
        guard !slug.isEmpty else { return UUID().uuidString.lowercased() }

        var candidate = slug
        var suffix = 2
        while topics.contains(where: { $0.id == candidate }) {
            candidate = "\(slug)-\(suffix)"
            suffix += 1
        }
        return candidate
    }
}
