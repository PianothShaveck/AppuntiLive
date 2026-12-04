import AppKit
import AppuntiLiveCore
import SwiftUI

struct TranscriptView: View {
    @Environment(LiveSessionController.self) private var controller

    @State private var isAtBottom = true
    @State private var hasUnseen = false
    @State private var renamingEntryID: UUID?

    private static let bottomID = "transcript-bottom"

    var body: some View {
        if controller.transcript.isEmpty {
            TranscriptEmptyState()
        } else {
            list
        }
    }

    private var list: some View {
        let names = controller.speakerCustomNames
        let l10n = controller.l10n
        let entries = controller.transcript

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(entries) { entry in
                        TranscriptRow(
                            entry: entry,
                            customName: names[entry.speakerId],
                            l10n: l10n,
                            controller: controller,
                            renamingEntryID: $renamingEntryID
                        )
                        .equatable()
                    }

                    // Sentinel: visible only when the user is at the bottom.
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                        .onAppear {
                            isAtBottom = true
                            hasUnseen = false
                        }
                        .onDisappear { isAtBottom = false }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .onAppear { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            .onChange(of: entries.count) { _, _ in
                if isAtBottom && renamingEntryID == nil {
                    proxy.scrollTo(Self.bottomID, anchor: .bottom)
                } else {
                    hasUnseen = true
                }
            }
            .overlay(alignment: .bottom) {
                if hasUnseen && !isAtBottom && renamingEntryID == nil {
                    Button {
                        proxy.scrollTo(Self.bottomID, anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.separator, lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n.latestTranscript)
                    .help(l10n.latestTranscript)
                    .padding(.bottom, 14)
                }
            }
        }
    }
}

// MARK: - Empty state

private struct TranscriptEmptyState: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        let listening = controller.phase == .recording
        VStack(spacing: 10) {
            Image(systemName: listening ? "waveform" : "quote.bubble")
                .font(.system(size: 26, weight: .light))
            Text(listening ? controller.l10n.listening : controller.l10n.transcriptTab)
                .font(.system(size: 13))
        }
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Row

private struct TranscriptRow: View, Equatable {
    let entry: TranscriptEntry
    let customName: String?
    let l10n: L10n
    let controller: LiveSessionController
    @Binding var renamingEntryID: UUID?

    @State private var draft = ""
    @FocusState private var isNameFocused: Bool

    nonisolated static func == (lhs: TranscriptRow, rhs: TranscriptRow) -> Bool {
        lhs.entry == rhs.entry && lhs.customName == rhs.customName && lhs.l10n.lang == rhs.l10n.lang
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SpeakerPill(
                    speakerId: entry.speakerId,
                    name: speakerName,
                    renameLabel: l10n.renameSpeaker,
                    rename: { beginRename() }
                )
                .popover(isPresented: renamePresentation, arrowEdge: .bottom) {
                    TextField(defaultSpeakerLabel, text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(width: 170)
                        .padding(10)
                        .focused($isNameFocused)
                        .onAppear { isNameFocused = true }
                        .onSubmit {
                            controller.renameSpeaker(speakerId: entry.speakerId, to: draft)
                            endRename()
                        }
                        .onExitCommand { endRename() }
                }
                Text(entry.formattedTimestamp)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Text(entry.text)
                .font(.system(size: 13.5))
                .lineSpacing(2.5)
                .foregroundStyle(.primary.opacity(0.9))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button(l10n.copyText) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(
                    "[\(entry.formattedTimestamp)] \(speakerName): \(entry.text)", forType: .string
                )
            }
            Button(l10n.renameSpeaker) { beginRename() }
        }
        .onDisappear { endRename() }
    }

    private var speakerName: String {
        guard let customName, !customName.isEmpty else { return defaultSpeakerLabel }
        return customName
    }

    private var defaultSpeakerLabel: String {
        l10n.speakerLabel(id: entry.speakerId, fallback: entry.defaultSpeakerLabel)
    }

    private var renamePresentation: Binding<Bool> {
        Binding(
            get: { renamingEntryID == entry.id },
            set: { if !$0 { endRename() } }
        )
    }

    private func beginRename() {
        draft = controller.speakerCustomNames[entry.speakerId] ?? ""
        renamingEntryID = entry.id
    }

    private func endRename() {
        if renamingEntryID == entry.id {
            renamingEntryID = nil
        }
    }
}

// MARK: - Speaker pill

private struct SpeakerPill: View {
    let speakerId: String
    let name: String
    let renameLabel: String
    let rename: () -> Void

    var body: some View {
        let color = SpeakerPalette.color(for: speakerId)

        Button {
            rename()
        } label: {
            Text(name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(color.opacity(0.13), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(renameLabel)
    }
}

enum SpeakerPalette {
    private static let colors: [Color] = [.blue, .teal, .purple, .orange, .pink, .indigo]

    /// Stable across launches (unlike `hashValue`). Numbered speakers
    /// ("speaker-1", "speaker-2", …) walk the palette in order.
    static func color(for speakerId: String) -> Color {
        let digits = speakerId.reversed().prefix { $0.isNumber }
        if !digits.isEmpty, let n = Int(String(digits.reversed())), n > 0 {
            return colors[(n - 1) % colors.count]
        }
        var hash: UInt32 = 5381
        for byte in speakerId.utf8 {
            hash = (hash &<< 5) &+ hash &+ UInt32(byte)
        }
        return colors[Int(hash % UInt32(colors.count))]
    }
}
