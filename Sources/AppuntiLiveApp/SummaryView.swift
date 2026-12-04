import AppKit
import AppuntiLiveCore
import SwiftUI

struct SummaryView: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        if controller.topics.isEmpty {
            SummaryEmptyState()
        } else {
            let recent = controller.recentlyUpdatedTopicIDs
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(controller.topics) { topic in
                        TopicCard(topic: topic, isRecent: recent.contains(topic.id))
                            .equatable()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .scrollIndicators(.automatic)
        }
    }
}

// MARK: - Empty state

private struct SummaryEmptyState: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        let listening = controller.phase == .recording
        VStack(spacing: 10) {
            Image(systemName: listening ? "waveform" : "text.alignleft")
                .font(.system(size: 26, weight: .light))
            Text(listening ? controller.l10n.listening : controller.l10n.summaryTab)
                .font(.system(size: 13))
        }
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Topic card

private struct TopicCard: View, Equatable {
    @Environment(LiveSessionController.self) private var controller
    @State private var isHovered = false
    @State private var copiedAt: Date?

    let topic: NoteTopic
    let isRecent: Bool

    nonisolated static func == (lhs: TopicCard, rhs: TopicCard) -> Bool {
        lhs.topic.id == rhs.topic.id
            && lhs.isRecent == rhs.isRecent
            && lhs.topic.title == rhs.topic.title
            && lhs.topic.bullets == rhs.topic.bullets
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text(topic.title)
                    .font(.system(size: 14, weight: .semibold))
                if isRecent {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                }
                Spacer(minLength: 4)
                Button {
                    copyTopic()
                } label: {
                    Image(systemName: copiedAt == nil ? "doc.on.doc" : "checkmark")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)
                .accessibilityLabel(controller.l10n.copyTopic)
                .help(controller.l10n.copyTopic)
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(topic.bullets.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 7) {
                        Text("•")
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text(topic.bullets[index])
                            .lineSpacing(3)
                            .foregroundStyle(.primary.opacity(0.88))
                    }
                    .font(.system(size: 13.5))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quaternary.opacity(0.5))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(controller.l10n.copyTopic) { copyTopic() }
            Button(controller.l10n.copyAllSummary) {
                copy(controller.topics.map(Self.copyText(for:)).joined(separator: "\n\n"))
            }
        }
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            do { try await Task.sleep(for: .seconds(1.2)) }
            catch { return }
            copiedAt = nil
        }
    }

    private func copyTopic() {
        copy(Self.copyText(for: topic))
        copiedAt = .now
    }

    private static func copyText(for topic: NoteTopic) -> String {
        ([topic.title] + topic.bullets.map { "• \($0)" }).joined(separator: "\n")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
