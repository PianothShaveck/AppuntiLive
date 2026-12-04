import AppKit
import AppuntiLiveCore
import SwiftUI
import WhisperKit

struct SettingsView: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        let l10n = controller.l10n

        TabView {
            Form {
                Section {
                    Picker(l10n.interfaceLanguageLabel, selection: controller.setting(\.uiLanguage)) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language == .system ? l10n.systemLanguage : language.nativeDisplayName)
                                .tag(language)
                        }
                    }
                    Toggle(l10n.speakerDiarizationLabel, isOn: controller.setting(\.enableSpeakerDiarization))
                        .disabled(controller.isAudioSessionBusy)
                }
                Section {
                    Toggle(l10n.saveAudioRecording, isOn: controller.setting(\.saveAudioRecording))
                        .disabled(controller.isAudioSessionBusy)
                } footer: {
                    Text(controller.settings.speechEngine == .macWhisperCLI
                         ? l10n.macWhisperAudioHint : l10n.saveAudioHint)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(l10n.generalTab, systemImage: "gearshape") }

            Form {
                Section {
                    SpeechEnginePicker()
                    AudioLanguagePicker()
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.parakeetLanguageHint)
                        if controller.settings.speechEngine != .whisperLargeV3Turbo {
                            Button(l10n.useWhisper) { controller.selectSpeechEngine(.whisperLargeV3Turbo) }
                                .controlSize(.small)
                                .disabled(controller.isAudioSessionBusy)
                        }
                    }
                }

                Section(l10n.setupAndModels) {
                    DependencyListSection(ids: [.parakeetV3, .speakerDiarizer, .whisperLargeV3Turbo, .codexCLI, .blackHole2ch])
                    Button(l10n.recheckButton, action: controller.refreshDependencies)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(l10n.modelsTab, systemImage: "cpu") }

            Form {
                Section {
                    Toggle(l10n.autoSummarizeLabel, isOn: controller.setting(\.autoSummarize))
                    Picker(l10n.intervalLabel, selection: controller.setting(\.summaryIntervalSeconds)) {
                        ForEach([30, 60, 90], id: \.self) { seconds in
                            Text(Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .abbreviated)
                                .locale(Locale(identifier: l10n.lang.rawValue))))
                                .tag(seconds)
                        }
                    }
                    .disabled(!controller.settings.autoSummarize)
                    Picker(l10n.providerLabel, selection: controller.setting(\.summaryProvider)) {
                        ForEach(SummaryProviderKind.allCases) { provider in
                            Text(l10n.providerName(provider)).tag(provider)
                        }
                    }
                } footer: {
                    Text(l10n.summaryDataHint)
                }
                Section(l10n.providerName(controller.settings.summaryProvider)) {
                    SummaryProviderSetup(provider: controller.settings.summaryProvider, showsModel: true)
                        .id(controller.settings.summaryProvider)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(l10n.summarySettingsTab, systemImage: "sparkles") }

            UpdatesSettingsView()
                .tabItem { Label(l10n.updatesTab, systemImage: "arrow.down.circle") }
        }
        .frame(width: 540, height: 470)
        .onAppear(perform: controller.refreshDependencies)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshDependencies()
        }
    }
}

struct SpeechEnginePicker: View {
    @Environment(LiveSessionController.self) private var controller
    var compact = false

    var body: some View {
        let l10n = controller.l10n
        Picker(l10n.transcriptionEngineLabel, selection: Binding(
            get: { controller.settings.speechEngine },
            set: controller.selectSpeechEngine
        )) {
            ForEach(SpeechEngineKind.allCases) { engine in
                Text(compact ? engine.shortName : l10n.engineName(engine)).tag(engine)
            }
        }
        .disabled(controller.isAudioSessionBusy)
    }
}

struct AudioLanguagePicker: View {
    @Environment(LiveSessionController.self) private var controller

    /// The core catalog supplies Parakeet and the common Whisper languages. Fill out the Whisper
    /// menu from the installed WhisperKit version so the picker also offers its other language codes.
    private static let whisperCodes = Constants.languageCodes

    var body: some View {
        let l10n = controller.l10n
        let locale = Locale(identifier: l10n.lang.rawValue)
        let engine = controller.settings.speechEngine
        let knownLanguages = TranscriptionLanguage.languages(for: engine)
        let knownCodes = knownLanguages.map(\.code)
        let codes = engine.supportsAllWhisperLanguages
            ? Self.whisperCodes.union(knownCodes)
            : Set(knownCodes)
        let names = Dictionary(uniqueKeysWithValues: knownLanguages.map { ($0.code, $0.nativeName) })
        let options = codes.subtracting(["auto"]).map { code in
            let localeCode = code == "jw" ? "jv" : code
            let name = locale.localizedString(forLanguageCode: localeCode) ?? names[code] ?? code.uppercased()
            return (code: code, name: name)
        }.sorted { lhs, rhs in
            let order = lhs.name.compare(rhs.name, options: .caseInsensitive, locale: locale)
            return order == .orderedSame ? lhs.code < rhs.code : order == .orderedAscending
        }

        Picker(l10n.transcriptionLanguageLabel, selection: Binding(
            get: {
                let code = controller.settings.transcriptionLanguageCode
                return codes.contains(code) ? code : "auto"
            },
            set: { controller.setting(\.transcriptionLanguageCode).wrappedValue = $0 }
        )) {
            Text(l10n.autoLanguage).tag("auto")
            ForEach(options, id: \.code) { option in
                Text(option.name).tag(option.code)
            }
        }
        .disabled(controller.isAudioSessionBusy)
    }
}

extension LiveSessionController {
    var isAudioSessionBusy: Bool { phase.isActive || phase == .warmingUp }
    var canRefreshSummary: Bool { !isSummarizing && !phase.isImporting && isSummarizerConfigured && !transcript.isEmpty }

    func setting<Value: Equatable>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in
                guard self.settings[keyPath: keyPath] != value else { return }
                self.settings[keyPath: keyPath] = value
                self.saveSettings()
            }
        )
    }

    func selectSpeechEngine(_ engine: SpeechEngineKind) {
        guard settings.speechEngine != engine, !isAudioSessionBusy else { return }
        var updated = settings
        updated.speechEngine = engine
        if !engine.supportsAllWhisperLanguages,
           !TranscriptionLanguage.languages(for: engine).contains(where: { $0.code == updated.transcriptionLanguageCode }) {
            updated.transcriptionLanguageCode = "auto"
        }
        settings = updated
        saveSettings()
    }
}

struct DependencyListSection: View {
    let ids: [DependencyID]

    var body: some View {
        ForEach(ids) { id in
            DependencyRow(id: id)
        }
    }
}

private struct DependencyRow: View {
    @Environment(LiveSessionController.self) private var controller
    let id: DependencyID

    var body: some View {
        let l10n = controller.l10n
        let state = controller.dependencyStates[id] ?? .unknown
        let needsCodexLogin = id == .codexCLI && canRetry(state)
            && (try? CodexSummarizer().checkAvailability()) != nil

        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(l10n.dependencyName(id))
                    Group {
                        if needsCodexLogin {
                            Text(l10n.signInRequired).foregroundStyle(.secondary)
                        } else {
                            status(for: state, l10n: l10n)
                        }
                    }
                    .font(.caption)
                }
                Spacer(minLength: 0)
                if id == .codexCLI && (state.isInstalled || needsCodexLogin) {
                    Button(l10n.signInWithChatGPT, action: controller.launchCodexLogin)
                } else if state == .notInstalled || canRetry(state) {
                    Button(id == .codexCLI ? l10n.installCodex : l10n.installButton) {
                        controller.installDependency(id)
                    }
                }
            }
            if case let .installing(progress, detail) = state {
                if progress > 0 {
                    ProgressView(value: min(progress, 1))
                        .accessibilityLabel(l10n.downloadingBadge)
                        .help(detail)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .accessibilityLabel(l10n.installingStatus)
                        .help(detail)
                }
            }
        }
    }

    @ViewBuilder
    private func status(for state: DependencyInstallState, l10n: L10n) -> some View {
        switch state {
        case .unknown:
            Text(l10n.checkingStatus).foregroundStyle(.secondary)
        case .notInstalled:
            Text(l10n.missingBadge).foregroundStyle(.secondary)
        case .installing:
            Text(l10n.installingStatus).foregroundStyle(.secondary)
        case .installed(let detail):
            Label(l10n.installedBadge, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .help(detail)
        case .failed(let detail):
            VStack(alignment: .leading, spacing: 2) {
                Label(l10n.failedStatus, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .help(detail)
        }
    }

    private func canRetry(_ state: DependencyInstallState) -> Bool {
        if case .failed = state { return true }
        return false
    }
}

struct SummaryProviderSetup: View {
    @Environment(LiveSessionController.self) private var controller
    let provider: SummaryProviderKind
    var showsModel = false

    var body: some View {
        let l10n = controller.l10n

        switch provider {
        case .geminiAPI:
            if showsModel {
                TextField(l10n.modelLabel, text: controller.setting(\.geminiModel))
            }
            Text(l10n.geminiGuide)
                .font(.callout)
                .foregroundStyle(.secondary)
            Link(l10n.openAIStudio, destination: URL(string: "https://aistudio.google.com/apikey")!)
            APIKeyEditor(provider: provider)
        case .codexCLI:
            if showsModel {
                Picker(l10n.codexModelLabel, selection: controller.setting(\.codexModel)) {
                    ForEach(CodexModelOption.allCases) { model in
                        Text(l10n.codexModelName(model)).tag(model)
                    }
                }
            }
            Text(l10n.codexGuide)
                .font(.callout)
                .foregroundStyle(.secondary)
            DependencyListSection(ids: [.codexCLI])
            Button(l10n.recheckButton, action: controller.refreshDependencies)
        case .openAIAPI:
            if showsModel {
                TextField(l10n.modelLabel, text: controller.setting(\.openAIModel))
                TextField(l10n.baseURLLabel, text: controller.setting(\.openAIBaseURL))
            }
            Text(l10n.openAIGuide)
                .font(.callout)
                .foregroundStyle(.secondary)
            APIKeyEditor(provider: provider)
        }
    }
}

private struct APIKeyEditor: View {
    @Environment(LiveSessionController.self) private var controller
    @State private var key = ""
    let provider: SummaryProviderKind

    var body: some View {
        let l10n = controller.l10n
        let isSaved = provider == .geminiAPI ? controller.geminiAPIKeyPresent : controller.openAIAPIKeyPresent

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SecureField(l10n.apiKeyLabel, text: $key)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                Button(l10n.saveButton, action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmedKey.isEmpty)
                Button(l10n.clearButton) {
                    controller.setAPIKey("", for: provider)
                    key = ""
                }
                .disabled(!isSaved)
            }
            Label(isSaved ? l10n.keychainSaved : l10n.keychainMissing, systemImage: isSaved ? "lock.fill" : "key")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var trimmedKey: String {
        key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmedKey.isEmpty else { return }
        controller.setAPIKey(trimmedKey, for: provider)
        key = ""
    }
}

private struct UpdatesSettingsView: View {
    @Environment(LiveSessionController.self) private var controller
    private let updater = AppUpdater()

    var body: some View {
        let l10n = controller.l10n

        Form {
            LabeledContent(l10n.installedVersionLabel, value: updater.installedVersion)
            if let url = URL(string: "https://github.com/\(updater.githubRepository)") {
                Link(l10n.githubRepositoryLabel, destination: url)
            }
            Toggle(l10n.autoCheckUpdatesLabel, isOn: controller.setting(\.autoCheckUpdates))
            Section {
                Button(l10n.checkUpdatesNow) { controller.checkForUpdates(manual: true) }
                    .disabled(controller.updateStatus == .checking || controller.updateStatus.isApplyingUpdate)
                if case .updateAvailable = controller.updateStatus {
                    Button(l10n.updateAvailableTitle) { controller.showUpdateSheet = true }
                        .buttonStyle(.borderedProminent)
                } else {
                    status
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var status: some View {
        let l10n = controller.l10n
        switch controller.updateStatus {
        case .idle, .updateAvailable:
            EmptyView()
        case .checking:
            ProgressView(l10n.checkingStatus).controlSize(.small)
        case .upToDate:
            Text(l10n.upToDateMessage).foregroundStyle(.secondary)
        case .downloading(let progress):
            ProgressView(l10n.downloadingBadge, value: progress)
        case .installing:
            ProgressView(l10n.installingStatus).controlSize(.small)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 2) {
                Label(l10n.failedStatus, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .help(message)
        }
    }
}
