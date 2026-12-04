import AppKit
import AppuntiLiveCore
import SwiftUI

struct SetupSheetView: View {
    @Environment(LiveSessionController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    @State private var summaryProvider: SummaryProviderKind?

    var body: some View {
        let l10n = controller.l10n

        VStack(alignment: .leading, spacing: 0) {
            Label(l10n.setupWelcome, systemImage: "waveform")
                .font(.title2.weight(.semibold))
                .padding(20)

            Form {
                Section(l10n.transcriptionEngineLabel) {
                    Text(l10n.setupSpeechGuide)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    SpeechEnginePicker()
                    MacWhisperModelPicker()
                    AudioLanguagePicker()
                    DependencyListSection(ids: speechDependencies)
                }

                Section(l10n.liveSummaries) {
                    Picker(l10n.providerLabel, selection: summarySelection) {
                        if summaryProvider == nil || !controller.isSummarizerConfigured {
                            Text(l10n.transcriptionOnly).tag(nil as SummaryProviderKind?)
                        }
                        ForEach(SummaryProviderKind.allCases) { provider in
                            Text(l10n.providerName(provider)).tag(Optional(provider))
                        }
                    }
                    if let provider = summaryProvider {
                        Text(l10n.summaryDataHint)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        SummaryProviderSetup(provider: provider, showsModel: provider == .openAIAPI)
                            .id(provider)
                    }
                }

                Section(l10n.callAudioSection) {
                    DependencyListSection(ids: [.blackHole2ch])
                    Text(l10n.blackHoleHint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .frame(height: 430)

            Divider()
            HStack {
                Button(l10n.recheckButton) { controller.refreshDependencies() }
                Spacer()
                Button(l10n.doneButton) { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(width: 500)
        .onAppear {
            // Initialize the picker without writing new settings.
            if controller.isSummarizerConfigured {
                summaryProvider = controller.settings.summaryProvider
            }
            controller.refreshDependencies()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshDependencies()
        }
    }

    private var summarySelection: Binding<SummaryProviderKind?> {
        Binding(
            get: { summaryProvider },
            set: { provider in
                summaryProvider = provider
                var settings = controller.settings
                if let provider { settings.summaryProvider = provider }
                settings.autoSummarize = provider != nil
                controller.settings = settings
                controller.saveSettings()
            }
        )
    }

    private var speechDependencies: [DependencyID] {
        switch controller.settings.speechEngine {
        case .parakeetV3: [.parakeetV3, .speakerDiarizer]
        case .whisperLargeV3Turbo: [.whisperLargeV3Turbo, .speakerDiarizer]
        case .macWhisperCLI: [.speakerDiarizer]
        }
    }
}
