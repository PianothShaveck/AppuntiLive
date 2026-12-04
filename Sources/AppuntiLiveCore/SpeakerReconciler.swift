import Foundation

public final class SpeakerReconciler: @unchecked Sendable {
    private struct Speaker {
        let id: String
        let label: String

        static func numbered(_ number: Int) -> Speaker {
            Speaker(id: "speaker-\(number)", label: "Speaker \(number)")
        }
    }

    private struct Span {
        let start: Int
        let end: Int
        let speaker: Speaker
    }

    private struct Vote {
        let speaker: Speaker
        var duration: Int
    }

    private let lock = NSLock()
    private var nextSpeaker = 1
    private var history = [Span]()
    private var lastActive: Span?

    public init() {}

    public var nextSpeakerNumber: Int {
        lock.withLock { nextSpeaker }
    }

    public func restoreNextSpeakerNumber(_ next: Int) {
        lock.withLock { nextSpeaker = max(1, next) }
    }

    public func reconcile(
        rawSegments: [RawTranscriptSegment],
        windowStartMs: Int,
        newSpeechStartMs: Int
    ) -> [TranscriptEntry] {
        lock.withLock {
            history.removeAll { $0.end <= windowStartMs }
            let overlap = history.filter { $0.start < newSpeechStartMs }
            let segments = rawSegments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }

            var votesByTag = [String: [String: Vote]]()
            var tags = [String]()
            for segment in segments {
                guard segment.speakerId == nil, let label = Self.label(of: segment), Self.isGeneric(label) else { continue }
                let tag = label.lowercased()
                if votesByTag[tag] == nil {
                    tags.append(tag)
                    votesByTag[tag] = [:]
                }
                Self.vote(
                    from: max(windowStartMs, windowStartMs + segment.start),
                    to: min(newSpeechStartMs, windowStartMs + segment.end),
                    using: overlap,
                    votes: &votesByTag[tag, default: [:]]
                )
            }

            var mappings = [String: Speaker]()
            var assignedIDs = Set<String>()
            let matches = tags.compactMap { tag -> (tag: String, vote: Vote)? in
                let ranked = Self.ranked(votesByTag[tag, default: [:]])
                guard let best = ranked.first, best.duration >= 250 else { return nil }
                let runnerUp = ranked.dropFirst().first?.duration ?? 0
                guard Double(best.duration) >= 1.4 * Double(runnerUp) else { return nil }
                return (tag, best)
            }.sorted {
                if $0.vote.duration == $1.vote.duration { return $0.tag < $1.tag }
                return $0.vote.duration > $1.vote.duration
            }
            for match in matches where assignedIDs.insert(match.vote.speaker.id).inserted {
                mappings[match.tag] = match.vote.speaker
            }

            var unlabeledVotes = [String: Vote]()
            Self.vote(from: windowStartMs, to: newSpeechStartMs, using: overlap, votes: &unlabeledVotes)
            let firstNewUnlabeled = segments.first {
                $0.speakerId == nil && Self.label(of: $0) == nil && windowStartMs + $0.end > newSpeechStartMs
            }
            var unlabeledSpeaker: Speaker?
            if let firstNewUnlabeled {
                let firstNewStart = max(newSpeechStartMs, windowStartMs + firstNewUnlabeled.start)
                unlabeledSpeaker = Self.ranked(unlabeledVotes).first?.speaker
                if unlabeledSpeaker == nil, let lastActive, firstNewStart - lastActive.end <= 15_000 {
                    unlabeledSpeaker = lastActive.speaker
                }
                if unlabeledSpeaker == nil {
                    unlabeledSpeaker = .numbered(1)
                    nextSpeaker = max(nextSpeaker, 2)
                }
            }

            var entries = [TranscriptEntry]()
            for segment in segments {
                let absoluteStart = windowStartMs + segment.start
                let end = windowStartMs + segment.end
                guard end > newSpeechStartMs else { continue }

                var start = absoluteStart
                var text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if absoluteStart < newSpeechStartMs {
                    start = newSpeechStartMs
                    if let words = segment.words, !words.isEmpty {
                        let retained = words.filter { windowStartMs + $0.start >= newSpeechStartMs - 60 }
                        guard let first = retained.first else { continue }
                        start = max(start, windowStartMs + first.start)
                        text = retained.reduce(into: "") { result, word in
                            result = Self.join(result, word.text.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    } else if end - newSpeechStartMs <= (end - absoluteStart) / 2 {
                        continue
                    }
                }
                guard !text.isEmpty, start < end else { continue }

                let speaker: Speaker
                if let id = segment.speakerId {
                    speaker = Speaker(id: id, label: Self.label(of: segment) ?? id)
                    if id.hasPrefix("speaker-"), let number = Int(id.dropFirst("speaker-".count)), number < Int.max {
                        nextSpeaker = max(nextSpeaker, number + 1)
                    }
                } else if let label = Self.label(of: segment) {
                    if Self.isGeneric(label) {
                        let tag = label.lowercased()
                        if let mapped = mappings[tag] {
                            speaker = mapped
                        } else {
                            speaker = .numbered(nextSpeaker)
                            nextSpeaker += 1
                            mappings[tag] = speaker
                        }
                    } else {
                        speaker = Speaker(id: "named:\(label)", label: label)
                    }
                } else {
                    guard let unlabeledSpeaker else { continue }
                    speaker = unlabeledSpeaker
                }

                let span = Span(start: start, end: end, speaker: speaker)
                history.append(span)
                if end >= (lastActive?.end ?? Int.min) {
                    lastActive = span
                }

                if let previous = entries.last, previous.speakerId == speaker.id, start - previous.endMs <= 1_200 {
                    entries[entries.count - 1] = TranscriptEntry(
                        id: previous.id,
                        startMs: min(previous.startMs, start),
                        endMs: max(previous.endMs, end),
                        speakerId: speaker.id,
                        defaultSpeakerLabel: speaker.label,
                        text: Self.join(previous.text, text)
                    )
                } else {
                    entries.append(TranscriptEntry(
                        startMs: start,
                        endMs: end,
                        speakerId: speaker.id,
                        defaultSpeakerLabel: speaker.label,
                        text: text
                    ))
                }
            }
            return entries
        }
    }

    public func reset() {
        lock.withLock {
            nextSpeaker = 1
            history.removeAll()
            lastActive = nil
        }
    }

    private static func label(of segment: RawTranscriptSegment) -> String? {
        guard let trimmed = segment.speaker?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func isGeneric(_ label: String) -> Bool {
        label.wholeMatch(of: /speaker[\s_-]*[0-9]+/.ignoresCase()) != nil
    }

    private static func vote(from start: Int, to end: Int, using overlap: [Span], votes: inout [String: Vote]) {
        guard end > start else { return }
        for span in overlap {
            let duration = min(end, span.end) - max(start, span.start)
            if duration > 0 {
                votes[span.speaker.id, default: Vote(speaker: span.speaker, duration: 0)].duration += duration
            }
        }
    }

    private static func ranked(_ votes: [String: Vote]) -> [Vote] {
        votes.values.sorted {
            if $0.duration == $1.duration { return $0.speaker.id < $1.speaker.id }
            return $0.duration > $1.duration
        }
    }

    static func join(_ left: String, _ right: String) -> String {
        guard !left.isEmpty else { return right }
        guard let first = right.first else { return left }
        return left + (",.;:!?，。！？、；：)]}".contains(first) ? "" : " ") + right
    }
}
