import AppuntiLiveCore
import SwiftUI

struct SpeakersToolbarButton: View {
    @Environment(LiveSessionController.self) private var controller
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "person.2")
                .frame(width: 18, height: 18)
                .overlay(alignment: .topTrailing) { SpeakerBadge() }
        }
        .accessibilityLabel(controller.l10n.speakersTooltip)
        .help(controller.l10n.speakersTooltip)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            SpeakersPopover()
        }
    }
}

private struct SpeakerBadge: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        if !controller.knownSpeakers.isEmpty {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 4, height: 4)
                .accessibilityHidden(true)
        }
    }
}

private struct SpeakersPopover: View {
    @Environment(LiveSessionController.self) private var controller
    @State private var newName = ""

    var body: some View {
        let speakers = controller.knownSpeakers

        VStack(spacing: 8) {
            if !speakers.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(speakers) { speaker in
                            SpeakerNameRow(speaker: speaker)
                                .frame(height: 28)
                        }
                    }
                }
                .frame(height: CGFloat(min(speakers.count, 8)) * 28)
                Divider()
            }

            HStack(spacing: 8) {
                TextField(controller.l10n.newSpeakerPlaceholder, text: $newName)
                    .onSubmit { addSpeaker() }
                Button {
                    addSpeaker()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 16)
                }
                .buttonStyle(.borderless)
                .disabled(trimmedNewName.isEmpty)
                .accessibilityLabel(controller.l10n.addSpeakerTooltip)
                .help(controller.l10n.addSpeakerTooltip)
            }
        }
        .font(.system(size: 12))
        .textFieldStyle(.roundedBorder)
        .padding(12)
        .frame(width: 312)
    }

    private var trimmedNewName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addSpeaker() {
        let name = trimmedNewName
        guard !name.isEmpty else { return }
        controller.addPredefinedSpeaker(name: name)
        newName = ""
    }
}

private struct SpeakerNameRow: View {
    @Environment(LiveSessionController.self) private var controller
    @FocusState private var isFocused: Bool
    @State private var draft: String?

    let speaker: SpeakerItem

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(SpeakerPalette.color(for: speaker.id))
                .frame(width: 6, height: 6)
            Text(defaultLabel)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 88, alignment: .leading)
            TextField(defaultLabel, text: Binding(
                get: { draft ?? speaker.customName },
                set: { draft = $0 }
            ))
            .focused($isFocused)
            .onSubmit { commit() }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }

            Button {
                commit()
            } label: {
                Image(systemName: "checkmark")
                    .frame(width: 16)
            }
            .buttonStyle(.borderless)
            .disabled(draft == nil)
            .accessibilityLabel(controller.l10n.saveNameTooltip)
            .help(controller.l10n.saveNameTooltip)
        }
        .onDisappear {
            if draft != nil, controller.knownSpeakers.contains(where: { $0.id == speaker.id }) {
                commit()
            }
        }
    }

    private var defaultLabel: String {
        controller.l10n.speakerLabel(id: speaker.id, fallback: speaker.defaultLabel)
    }

    private func commit() {
        guard let draft else { return }
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != speaker.customName {
            controller.renameSpeaker(speakerId: speaker.id, to: name)
        }
        self.draft = nil
    }
}
