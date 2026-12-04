import Foundation
import Observation

@MainActor
protocol SessionAudioCapture {
    static func requestMicrophonePermission() async -> Bool
    func start(
        deviceID: UInt32?,
        onPCMFrame: @escaping @Sendable (Data, Float) -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) throws
    func stop()
}

extension AudioCaptureEngine: SessionAudioCapture {}

private final class RecordingSegments: @unchecked Sendable {
    let segments: AsyncThrowingStream<AudioSegment, Error>
    private let continuation: AsyncThrowingStream<AudioSegment, Error>.Continuation
    private let queue = DispatchQueue(label: "AppuntiLive.Segmenter", qos: .userInitiated)
    private let segmenter: SpeechSegmenter
    private let levelMonitor: AudioLevelMonitor
    private var audioRecorder: SessionAudioRecorder?
    // Accessed only on queue. The production capture callback already runs off the main thread.
    private var acceptingFrames = true
    private var closed = false
    private var capturedFrames = 0

    init(maxSegmentSeconds: Int, levelMonitor: AudioLevelMonitor, audioRecorder: SessionAudioRecorder?) {
        (segments, continuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(12))
        segmenter = SpeechSegmenter(maxSegmentSeconds: maxSegmentSeconds)
        self.levelMonitor = levelMonitor
        self.audioRecorder = audioRecorder
    }

    func append(_ pcm: Data, level: Float) {
        queue.sync {
            guard acceptingFrames else { return }
            levelMonitor.set(level)
            audioRecorder?.append(pcm16Mono16k: pcm)
            capturedFrames += 1
            if let segment = segmenter.append(pcm20msFrame: pcm),
               case .dropped = continuation.yield(segment) {
                acceptingFrames = false
                continuation.finish(throwing: AppuntiError.audioCaptureFailed("Coda dei segmenti audio piena."))
            }
        }
    }

    func disableAudioSaving() {
        queue.sync { audioRecorder = nil }
    }

    func fail(_ error: Error) {
        queue.sync {
            guard acceptingFrames else { return }
            acceptingFrames = false
            continuation.finish(throwing: error)
        }
    }

    func finish() async -> (segment: AudioSegment?, durationMs: Int) {
        await withCheckedContinuation { result in
            queue.async {
                self.close()
                result.resume(returning: (self.segmenter.flush(), self.capturedFrames * 20))
            }
        }
    }

    func stopAcceptingFrames() {
        queue.sync { close() }
    }

    private func close() {
        guard !closed else { return }
        closed = true
        acceptingFrames = false
        levelMonitor.set(0)
        continuation.finish()
    }
}

@MainActor
@Observable
public final class LiveSessionController {
    public var selectedTab: AppTab = .summary
    public var phase: SessionPhase = .idle
    public var devices: [AudioInputDevice] = []
    public var selectedDeviceID: UInt32?
    public var audioLevel: Float = 0
    public let audioLevelMonitor = AudioLevelMonitor()
    public var transcript: [TranscriptEntry] = [] { didSet { saveCurrent() } }
    public var speakerCustomNames: [String: String] = [:] {
        didSet {
            guard speakerCustomNames != oldValue, !updatingSession else { return }
            speakerNamesRevision = UUID()
            speakerNamesDirty = true
            saveCurrent()
        }
    }
    public var topics: [NoteTopic] = [] { didSet { saveCurrent() } }
    public var recentlyUpdatedTopicIDs: Set<String> = []
    public var pendingTranscriptionCount: Int = 0
    public var isSummarizing: Bool = false
    public var settings = AppSettings() {
        didSet {
            guard settings != oldValue else { return }
            if oldValue.saveAudioRecording, !settings.saveAudioRecording {
                recordingSegments?.disableAudioSaving()
                audioRecorder.stop(keepFile: false)
            }
            if settings.speechEngine != oldValue.speechEngine
                || settings.macWhisperModelID != oldValue.macWhisperModelID {
                parakeetModelName = nil
            }
            saveSettings()
        }
    }
    public var parakeetModelName: String?
    public var macWhisperModels: [MacWhisperModelOption] = []
    public var isLoadingMacWhisperModels = false
    public var lastError: String?
    public var lastSummaryAt: Date?
    public var elapsedSeconds: Int = 0
    public private(set) var archivedSessions: [SavedSessionSummary] = []
    public var savedAudioURL: URL?
    public var dependencyStates: [DependencyID: DependencyInstallState] = [:]
    public var showSetupSheet = false
    public var updateStatus: UpdateCheckStatus = .idle
    public var showUpdateSheet = false
    public var geminiAPIKeyPresent = false
    public var openAIAPIKeyPresent = false
    public var onRequestTerminate: (@MainActor () -> Void)?

    public var activeEngineLabel: String { settings.speechEngine.displayName }
    public var l10n: L10n { L10n(settings.uiLanguage) }

    public var activeAudioSupportsAllWhisperLanguages: Bool {
        switch settings.speechEngine {
        case .whisperLargeV3Turbo: return true
        case .parakeetV3: return false
        case .macWhisperCLI: return macWhisperSupportsAllLanguages(modelID: settings.macWhisperModelID)
        }
    }

    private func macWhisperSupportsAllLanguages(modelID: String?) -> Bool {
        if let modelID {
            return MacWhisperClient.model(withID: modelID, in: macWhisperModels)?.supportsAllWhisperLanguages
                ?? !modelID.localizedCaseInsensitiveContains("parakeet")
        }
        return MacWhisperClient.automaticModel(in: macWhisperModels)?.supportsAllWhisperLanguages ?? true
    }

    public var isActiveEngineReady: Bool {
        if parakeetModelName != nil { return true }
        if let id = activeEngineDependency { return dependencyStates[id]?.isInstalled == true }
        return (transcriptionBackend as? UnifiedTranscriptionService)?.isMacWhisperCLIInstalled == true
    }

    public var isSummarizerConfigured: Bool {
        guard summarizationBackend is UnifiedSummarizer else {
            return (try? summarizationBackend.checkAvailability()) != nil
        }
        switch settings.summaryProvider {
        case .codexCLI:
            if let state = dependencyStates[.codexCLI] { return state.isInstalled }
            return (try? summarizationBackend.checkAvailability()) != nil
        case .geminiAPI: return geminiAPIKeyPresent && !settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .openAIAPI:
            return openAIAPIKeyPresent && !settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (try? CloudAPISummarizer.openAIEndpoint(settings.openAIBaseURL)) != nil
        }
    }

    private var activeEngineDependency: DependencyID? {
        switch settings.speechEngine {
        case .parakeetV3: return .parakeetV3
        case .whisperLargeV3Turbo: return .whisperLargeV3Turbo
        case .macWhisperCLI: return nil
        }
    }

    private let transcriptionBackend: any TranscriptionBackend
    private let summarizationBackend: any SummarizationBackend
    private let deviceManager: AudioDeviceManager
    private let captureEngine: any SessionAudioCapture
    private let persistence: SessionPersistence
    private let dependencyManager: DependencyManager?
    private let audioRecorder: SessionAudioRecorder
    private let updater: AppUpdater?
    @ObservationIgnored private var cachedVoiceprints: [SpeakerVoiceprint] = []
    @ObservationIgnored private var speakerStateTask: Task<Void, Never>?
    @ObservationIgnored private var dependencyCheckTask: Task<Void, Never>?
    @ObservationIgnored private var dependencyInstallIDs: [DependencyID: UUID] = [:]
    @ObservationIgnored private var speechConfigurationTask: Task<Void, Never>?
    @ObservationIgnored private var macWhisperModelsTask: Task<Void, Never>?
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    private let reconciler = SpeakerReconciler()

    @ObservationIgnored private var recordingSegments: RecordingSegments?
    @ObservationIgnored private var noteStore = NoteStore()
    @ObservationIgnored private var segmentQueue: [AudioSegment] = []
    @ObservationIgnored private var recordingLanguage = LanguageOption.italian.rawValue
    @ObservationIgnored private var sessionTimeOffsetMs = 0
    @ObservationIgnored private var transcribedThroughMs = 0
    @ObservationIgnored private var accumulatedRecordingTime = Duration.zero
    @ObservationIgnored private var recordingStartedAt: ContinuousClock.Instant?
    @ObservationIgnored private var summarizedCount = 0
    @ObservationIgnored private var summarizedTail: TranscriptEntry?
    @ObservationIgnored private var speakerNamesDirty = false
    @ObservationIgnored private var speakerNamesRevision = UUID()
    @ObservationIgnored private var inFlightRenames: [(from: String, to: String)] = []
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var sessionCreatedAt = Date()
    @ObservationIgnored private var updatingSession = false
    @ObservationIgnored private var preparedOnLaunch = false
    @ObservationIgnored private var launchTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var segmentTask: Task<Void, Never>?
    @ObservationIgnored private var transcriptionTask: Task<Void, Never>?
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var highlightTask: Task<Void, Never>?
    @ObservationIgnored private var importTask: Task<Void, Never>?
    @ObservationIgnored private var historyTask: Task<Void, Never>?

    public convenience init(
        transcriptionBackend: (any TranscriptionBackend)? = nil,
        summarizationBackend: (any SummarizationBackend)? = nil,
        deviceManager: AudioDeviceManager = AudioDeviceManager(),
        captureEngine: AudioCaptureEngine = AudioCaptureEngine(),
        persistence: SessionPersistence = SessionPersistence(),
        audioRecorder: SessionAudioRecorder = SessionAudioRecorder(),
        updater: AppUpdater = AppUpdater()
    ) {
        let parakeet = FluidParakeetEngine()
        let whisper = WhisperKitEngine()
        let diarizer = VoiceprintDiarizer()
        let codex = CodexSummarizer()
        self.init(
            transcriptionBackend: transcriptionBackend ?? UnifiedTranscriptionService(
                parakeet: parakeet, whisper: whisper, diarizer: diarizer
            ),
            summarizationBackend: summarizationBackend ?? UnifiedSummarizer(codex: codex),
            deviceManager: deviceManager, audioCapture: captureEngine, persistence: persistence,
            dependencyManager: DependencyManager(parakeet: parakeet, whisper: whisper, diarizer: diarizer, codex: codex),
            audioRecorder: audioRecorder, updater: updater
        )
    }

    init(
        transcriptionBackend: any TranscriptionBackend,
        summarizationBackend: any SummarizationBackend,
        deviceManager: AudioDeviceManager = AudioDeviceManager(),
        audioCapture: any SessionAudioCapture,
        persistence: SessionPersistence = SessionPersistence(),
        dependencyManager: DependencyManager? = nil,
        audioRecorder: SessionAudioRecorder = SessionAudioRecorder(),
        updater: AppUpdater? = nil
    ) {
        self.transcriptionBackend = transcriptionBackend
        self.summarizationBackend = summarizationBackend
        self.deviceManager = deviceManager
        self.captureEngine = audioCapture
        self.persistence = persistence
        self.dependencyManager = dependencyManager
        self.audioRecorder = audioRecorder
        self.updater = updater
    }

    deinit {
        recordingSegments?.stopAcceptingFrames()
        for task in [launchTask, startTask, segmentTask, transcriptionTask, summaryTask, finishTask, clockTask,
                     highlightTask, importTask, historyTask, speakerStateTask, dependencyCheckTask, updateTask,
                     speechConfigurationTask, macWhisperModelsTask] {
            task?.cancel()
        }
        audioRecorder.stop()
    }

    public func displayName(for speakerId: String, fallback: String) -> String {
        if let name = speakerCustomNames[speakerId], !name.isEmpty { return name }
        return fallback
    }

    public var knownSpeakers: [SpeakerItem] {
        var labels: [String: String] = [:]
        for entry in transcript where labels[entry.speakerId] == nil {
            labels[entry.speakerId] = entry.defaultSpeakerLabel
        }
        for id in speakerCustomNames.keys where labels[id] == nil {
            labels[id] = Self.defaultLabel(for: id)
        }
        return labels.map { id, label in
            SpeakerItem(id: id, defaultLabel: label, customName: speakerCustomNames[id] ?? "")
        }.sorted { lhs, rhs in
            let left = Self.speakerNumber(for: lhs.id)
            let right = Self.speakerNumber(for: rhs.id)
            if let left, let right, left != right { return left < right }
            if (left != nil) != (right != nil) { return left != nil }
            let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    public func addPredefinedSpeaker(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var number = 1
        while let customName = speakerCustomNames["speaker-\(number)"], !customName.isEmpty { number += 1 }
        renameSpeaker(speakerId: "speaker-\(number)", to: trimmed)
    }

    public func renameSpeaker(speakerId: String, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultLabel = transcript.first { $0.speakerId == speakerId }?.defaultSpeakerLabel
            ?? Self.defaultLabel(for: speakerId)
        let previousName = displayName(for: speakerId, fallback: defaultLabel)
        let replacement = name.isEmpty ? defaultLabel : name
        guard speakerCustomNames[speakerId] != (name.isEmpty ? nil : name) else { return }

        updatingSession = true
        speakerCustomNames[speakerId] = name.isEmpty ? nil : name
        speakerNamesRevision = UUID()
        speakerNamesDirty = true
        if noteStore.topics != topics { noteStore = NoteStore(topics: topics) }
        var changed: Set<String> = []
        let oldLabels = previousName.caseInsensitiveCompare(defaultLabel) == .orderedSame
            ? [previousName] : [previousName, defaultLabel]
        for label in oldLabels where label != replacement {
            changed.formUnion(noteStore.replaceSpeakerLabel(from: label, to: replacement))
            if isSummarizing { inFlightRenames.append((label, replacement)) }
        }
        if !changed.isEmpty {
            topics = noteStore.topics
            highlightTopics(changed)
        }
        updatingSession = false
        saveCurrent()
    }

    public func speakerNameMapping() -> [String: String] {
        guard !speakerCustomNames.isEmpty else { return [:] }
        var mapping: [String: String] = [:]
        for speaker in knownSpeakers where !speaker.customName.isEmpty && speaker.customName != speaker.defaultLabel {
            mapping[speaker.defaultLabel] = speaker.customName
        }
        return mapping
    }

    private static func speakerNumber(for id: String) -> Int? {
        guard id.hasPrefix("speaker-"), let number = Int(id.dropFirst("speaker-".count)), number > 0 else { return nil }
        return number
    }

    private static func defaultLabel(for id: String) -> String {
        if let number = speakerNumber(for: id) { return "Speaker \(number)" }
        if id.hasPrefix("named:") { return String(id.dropFirst("named:".count)) }
        return id
    }

    public func prepareOnLaunch() {
        guard !preparedOnLaunch else { return }
        preparedOnLaunch = true
        if let savedSettings = persistence.loadSettings() { settings = savedSettings }
        if transcript.isEmpty, topics.isEmpty, let session = persistence.loadCurrent() { restore(session) }
        archivedSessions = persistence.listArchivedSessions()
        refreshDevices()
        deviceManager.startObserving { [weak self] devices in
            Task { @MainActor in self?.setDevices(devices) }
        }
        if summarizationBackend is UnifiedSummarizer { refreshAPIKeyPresence() }
        if settings.autoCheckUpdates { checkForUpdates(manual: false) }
        let configuration = scheduleSpeechConfiguration()
        checkDependencies(showSetupIfNeeded: true)

        let transcription = transcriptionBackend
        let speakerState = speakerStateTask
        launchTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.launchTask = nil } }
            await speakerState?.value
            await configuration.value
            guard !Task.isCancelled, let currentSettings = self?.settings else { return }
            if transcription is UnifiedTranscriptionService {
                if currentSettings.speechEngine == .macWhisperCLI {
                    self?.refreshMacWhisperModels(forceRefresh: false)
                    await self?.macWhisperModelsTask?.value
                }
                await transcription.warmUp(language: currentSettings.transcriptionLanguageCode)
                return
            }
            guard !(transcription is MacWhisperClient) else { return }
            if let model = try? await transcription.checkAvailability(), !Task.isCancelled {
                self?.parakeetModelName = model
                await transcription.warmUp(language: currentSettings.transcriptionLanguageCode)
            }
        }
    }

    public func saveSettings() {
        persistence.saveSettings(settings)
        (summarizationBackend as? UnifiedSummarizer)?.updateSettings(settings)
    }

    @discardableResult
    private func scheduleSpeechConfiguration() -> Task<Void, Never> {
        let previous = speechConfigurationTask
        let backend = transcriptionBackend
        let manager = dependencyManager
        let settings = self.settings
        let task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await Self.configureSpeech(backend, settings: settings, dependencyManager: manager)
        }
        speechConfigurationTask = task
        return task
    }

    private static func configureSpeech(
        _ backend: any TranscriptionBackend, settings: AppSettings, dependencyManager: DependencyManager?
    ) async {
        func directoryURL(_ path: String?) -> URL? {
            guard let path, !path.isEmpty else { return nil }
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        let parakeet = directoryURL(settings.customParakeetDirectory)
        let diarizer = directoryURL(settings.customDiarizerDirectory)
        let whisper = directoryURL(settings.customWhisperDirectory)
        if let service = backend as? UnifiedTranscriptionService {
            await service.configure(
                engine: settings.speechEngine, enableDiarization: settings.enableSpeakerDiarization,
                macWhisperModelID: settings.macWhisperModelID, customParakeetDirectory: parakeet,
                customDiarizerDirectory: diarizer, customWhisperDirectory: whisper
            )
        } else if let client = backend as? MacWhisperClient {
            await client.configure(preferredModelID: settings.macWhisperModelID)
        }
        await dependencyManager?.setCustomDirectory(parakeet, for: .parakeetV3)
        await dependencyManager?.setCustomDirectory(diarizer, for: .speakerDiarizer)
        await dependencyManager?.setCustomDirectory(whisper, for: .whisperLargeV3Turbo)
    }

    public func refreshMacWhisperModels(forceRefresh: Bool = true) {
        guard let service = transcriptionBackend as? UnifiedTranscriptionService, !isLoadingMacWhisperModels,
              forceRefresh || settings.speechEngine == .macWhisperCLI else { return }
        isLoadingMacWhisperModels = true
        macWhisperModelsTask = Task { [weak self] in
            defer {
                self?.isLoadingMacWhisperModels = false
                self?.macWhisperModelsTask = nil
            }
            guard forceRefresh || self?.settings.speechEngine == .macWhisperCLI else { return }
            do {
                let models = try await service.listMacWhisperModels(forceRefresh: forceRefresh)
                guard !Task.isCancelled, let self else { return }
                self.macWhisperModels = models
                let model: MacWhisperModelOption?
                if let selected = self.settings.macWhisperModelID {
                    model = MacWhisperClient.model(withID: selected, in: models)
                } else {
                    model = MacWhisperClient.automaticModel(in: models)
                }
                if let model { self.selectMacWhisperModel(model.id) }
            } catch {
                guard !Task.isCancelled, let self,
                      forceRefresh || self.settings.speechEngine == .macWhisperCLI else { return }
                self.lastError = error.localizedDescription
            }
        }
    }

    public func selectMacWhisperModel(_ id: String?) {
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = settings
        updated.macWhisperModelID = trimmed == "" ? nil : trimmed
        if updated.speechEngine == .macWhisperCLI,
           !macWhisperSupportsAllLanguages(modelID: updated.macWhisperModelID),
           !TranscriptionLanguage.forCode(updated.transcriptionLanguageCode).supportedByParakeetV3 {
            updated.transcriptionLanguageCode = "auto"
        }
        guard updated != settings else { return }
        settings = updated
        scheduleSpeechConfiguration()
    }

    public func customModelDirectory(for id: DependencyID) -> String? {
        switch id {
        case .parakeetV3: return settings.customParakeetDirectory
        case .speakerDiarizer: return settings.customDiarizerDirectory
        case .whisperLargeV3Turbo: return settings.customWhisperDirectory
        case .codexCLI, .blackHole2ch: return nil
        }
    }

    public func setCustomModelDirectory(_ url: URL?, for id: DependencyID) {
        let path = url?.standardizedFileURL.path
        guard path != customModelDirectory(for: id) else { return }
        var updated = settings
        switch id {
        case .parakeetV3: updated.customParakeetDirectory = path
        case .speakerDiarizer: updated.customDiarizerDirectory = path
        case .whisperLargeV3Turbo: updated.customWhisperDirectory = path
        case .codexCLI, .blackHole2ch: return
        }
        settings = updated
        if id == activeEngineDependency { parakeetModelName = nil }
        dependencyInstallIDs[id] = nil
        dependencyStates[id] = .unknown
        scheduleSpeechConfiguration()
        refreshDependencies()
    }

    public func setAPIKey(_ key: String, for provider: SummaryProviderKind) {
        switch provider {
        case .geminiAPI: KeychainStore.save(key, for: .geminiAPIKey)
        case .openAIAPI: KeychainStore.save(key, for: .openAIAPIKey)
        case .codexCLI: return
        }
        refreshAPIKeyPresence()
    }

    private func refreshAPIKeyPresence() {
        geminiAPIKeyPresent = KeychainStore.hasKey(.geminiAPIKey)
        openAIAPIKeyPresent = KeychainStore.hasKey(.openAIAPIKey)
    }

    public func refreshDependencies() {
        checkDependencies(showSetupIfNeeded: false)
    }

    private func checkDependencies(showSetupIfNeeded: Bool) {
        guard let dependencyManager else { return }
        dependencyCheckTask?.cancel()
        let statesAtStart = dependencyStates
        let configuration = speechConfigurationTask
        dependencyCheckTask = Task { [weak self] in
            await configuration?.value
            guard !Task.isCancelled else { return }
            let states = await dependencyManager.checkAll()
            guard !Task.isCancelled, let self else { return }
            for (id, state) in states
                where self.dependencyStates[id] == statesAtStart[id] && self.dependencyStates[id]?.isInstalling != true {
                self.dependencyStates[id] = state
            }
            self.dependencyCheckTask = nil
            if showSetupIfNeeded, self.transcript.isEmpty, let id = self.activeEngineDependency,
               self.dependencyStates[id] == .notInstalled {
                self.showSetupSheet = true
            }
        }
    }

    public func installDependency(_ id: DependencyID) {
        guard let dependencyManager, dependencyStates[id]?.isInstalling != true else { return }
        dependencyStates[id] = .installing(progress: 0, detail: l10n.downloadingBadge)
        let configuration = speechConfigurationTask
        let installID = UUID()
        dependencyInstallIDs[id] = installID
        Task { [weak self] in
            await configuration?.value
            guard self?.dependencyInstallIDs[id] == installID else { return }
            defer {
                if self?.dependencyInstallIDs[id] == installID { self?.dependencyInstallIDs[id] = nil }
            }
            do {
                let state = try await dependencyManager.install(id) { [weak self] fraction, detail in
                    Task { @MainActor in
                        guard let self, self.dependencyInstallIDs[id] == installID,
                              case .installing(let previous, _) = self.dependencyStates[id],
                              fraction >= previous else { return }
                        self.dependencyStates[id] = .installing(progress: fraction, detail: detail)
                    }
                }
                guard let self, self.dependencyInstallIDs[id] == installID else { return }
                self.dependencyStates[id] = state
                if id == .blackHole2ch { self.refreshDevices() }
            } catch {
                guard let self, self.dependencyInstallIDs[id] == installID else { return }
                self.dependencyStates[id] = .failed(error.localizedDescription)
            }
        }
    }

    public func launchCodexLogin() {
        guard let dependencyManager else { return }
        Task { [weak self] in
            do {
                try await dependencyManager.launchCodexLogin()
                self?.refreshDependencies()
            } catch {
                self?.lastError = error.localizedDescription
            }
        }
    }

    public func deleteSavedAudio() {
        guard let savedAudioURL else { return }
        audioRecorder.deleteFile(at: savedAudioURL)
        guard !FileManager.default.fileExists(atPath: savedAudioURL.path) else {
            lastError = AppuntiError.audioCaptureFailed("Could not delete the saved recording.").localizedDescription
            return
        }
        self.savedAudioURL = nil
        saveCurrent()
    }

    public func checkForUpdates(manual: Bool) {
        guard let updater else { return }
        if updateTask != nil {
            if manual { showUpdateSheet = true }
            return
        }
        updateStatus = .checking
        if manual { showUpdateSheet = true }
        updateTask = Task { [weak self] in
            defer { self?.updateTask = nil }
            do {
                let release = try await updater.checkLatestRelease()
                guard !Task.isCancelled, let self else { return }
                if let release, manual || self.showUpdateSheet || release.version != self.settings.skippedUpdateVersion {
                    self.updateStatus = .updateAvailable(release)
                    self.showUpdateSheet = true
                } else {
                    self.updateStatus = .upToDate(currentVersion: updater.installedVersion)
                }
            } catch {
                if !Task.isCancelled { self?.updateStatus = .failed(error.localizedDescription) }
            }
        }
    }

    public func installAvailableUpdate() {
        guard let updater, updateTask == nil, case .updateAvailable(let release) = updateStatus else { return }
        updateStatus = .downloading(0)
        updateTask = Task { [weak self] in
            defer { self?.updateTask = nil }
            do {
                try await updater.downloadAndInstall(release: release) { [weak self] progress in
                    Task { @MainActor in
                        guard let self, case .downloading(let previous) = self.updateStatus, progress >= previous else { return }
                        self.updateStatus = .downloading(progress)
                    }
                }
                guard let self else { return }
                self.updateStatus = .installing
                self.persistNowSync()
                self.onRequestTerminate?()
            } catch {
                self?.updateStatus = .failed(error.localizedDescription)
            }
        }
    }

    public func skipAvailableUpdate() {
        guard case .updateAvailable(let release) = updateStatus else { return }
        settings.skippedUpdateVersion = release.version
        showUpdateSheet = false
        updateStatus = .idle
    }

    public func refreshDevices() {
        setDevices(AudioDeviceManager.listInputDevices())
    }

    private func setDevices(_ newDevices: [AudioInputDevice]) {
        devices = newDevices
        if let selectedDeviceID, newDevices.contains(where: { $0.id == selectedDeviceID }) { return }
        let blackHole = newDevices.filter { $0.name.caseInsensitiveCompare("BlackHole 2ch") == .orderedSame }
        selectedDeviceID = blackHole.first(where: \.isDefault)?.id ?? blackHole.first?.id
            ?? newDevices.first(where: \.isDefault)?.id ?? AudioDeviceManager.defaultInputDeviceID()
    }

    public func toggleRecording() {
        switch phase {
        case .recording, .warmingUp: stopRecording()
        case .idle, .error: startRecording()
        case .finishing, .importing: break
        }
    }

    public func startRecording() {
        guard phase == .idle || isInError else { return }
        phase = .warmingUp
        lastError = nil

        let transcription = transcriptionBackend
        let preparation = launchTask
        let speakerState = speakerStateTask
        let captureType = type(of: captureEngine)
        startTask = Task { [weak self] in
            do {
                await preparation?.value
                await speakerState?.value
                try Task.checkCancellation()
                await self?.scheduleSpeechConfiguration().value
                try Task.checkCancellation()
                let model = try await transcription.checkAvailability()
                try Task.checkCancellation()
                let permitted = await captureType.requestMicrophonePermission()
                try Task.checkCancellation()
                guard permitted else { throw AppuntiError.microphonePermissionDenied }
                self?.parakeetModelName = model
                try self?.beginCapture()
                self?.lastError = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.handleMissingModel(error)
                let message = error.localizedDescription
                self.lastError = message
                self.phase = .error(message)
            }
            if !Task.isCancelled { self?.startTask = nil }
        }
    }

    private func handleMissingModel(_ error: Error) {
        guard case AppuntiError.modelNotInstalled = error else { return }
        parakeetModelName = nil
        if let id = activeEngineDependency, dependencyStates[id]?.isInstalling != true {
            dependencyStates[id] = .notInstalled
        }
        showSetupSheet = true
    }

    private var isInError: Bool {
        if case .error = phase { return true }
        return false
    }

    private func beginCapture() throws {
        let recorder = settings.saveAudioRecording ? audioRecorder : nil
        _ = try recorder?.start(sessionID: sessionID)
        let recording = RecordingSegments(
            maxSegmentSeconds: settings.maxSegmentSeconds, levelMonitor: audioLevelMonitor, audioRecorder: recorder
        )
        recordingLanguage = settings.transcriptionLanguageCode
        do {
            try captureEngine.start(deviceID: selectedDeviceID) { data, level in
                recording.append(data, level: level)
            } onError: { error in
                recording.fail(error)
            }
        } catch {
            recording.stopAcceptingFrames()
            recorder?.stop(keepFile: false)
            throw error
        }

        recordingSegments = recording
        let startedAt = ContinuousClock.now
        recordingStartedAt = startedAt
        phase = .recording
        segmentTask = Task { [weak self] in
            do {
                for try await segment in recording.segments {
                    guard !Task.isCancelled, let self else { return }
                    guard self.enqueue(segment) else {
                        self.lastError = AppuntiError.audioCaptureFailed(
                            "Transcription queue full. Recording stopped."
                        ).localizedDescription
                        self.stopRecording()
                        return
                    }
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.lastError = error.localizedDescription
                self.stopRecording()
            }
        }
        startClock(at: startedAt)
    }

    private func enqueue(_ segment: AudioSegment) -> Bool {
        guard pendingTranscriptionCount < 12 else { return false }
        let offset = sessionTimeOffsetMs
        segmentQueue.append(AudioSegment(
            windowStartMs: segment.windowStartMs + offset,
            newSpeechStartMs: segment.newSpeechStartMs + offset,
            endMs: segment.endMs + offset,
            pcm16Mono16k: segment.pcm16Mono16k
        ))
        pendingTranscriptionCount += 1
        startTranscribing()
        return true
    }

    private func startTranscribing() {
        guard transcriptionTask == nil else { return }
        let backend = transcriptionBackend
        let language = recordingLanguage
        transcriptionTask = Task { [weak self] in
            while !Task.isCancelled, let segment = self?.takeNextSegment() {
                do {
                    let raw: [RawTranscriptSegment]
                    if let native = backend as? UnifiedTranscriptionService {
                        raw = try await native.transcribe(
                            pcm16Mono16k: segment.pcm16Mono16k, language: language, atTimeMs: segment.windowStartMs
                        )
                    } else {
                        raw = try await backend.transcribe(pcm16Mono16k: segment.pcm16Mono16k, language: language)
                    }
                    guard !Task.isCancelled else { return }
                    let voiceprints = await backend.exportVoiceprints()
                    guard !Task.isCancelled, let self else { return }
                    self.cachedVoiceprints = voiceprints
                    let entries = self.reconciler.reconcile(
                        rawSegments: raw, windowStartMs: segment.windowStartMs,
                        newSpeechStartMs: segment.newSpeechStartMs
                    )
                    self.transcribedThroughMs = segment.endMs
                    self.appendTranscript(entries)
                    if entries.isEmpty { self.saveCurrent() }
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.lastError = error.localizedDescription
                }
                self?.pendingTranscriptionCount -= 1
            }
            if !Task.isCancelled { self?.transcriptionTask = nil }
        }
    }

    private func takeNextSegment() -> AudioSegment? {
        segmentQueue.isEmpty ? nil : segmentQueue.removeFirst()
    }

    private func appendTranscript(_ entries: [TranscriptEntry]) {
        guard !entries.isEmpty else { return }
        var merged = transcript
        for entry in entries {
            if let last = merged.last,
               last.speakerId == entry.speakerId,
               entry.startMs - last.endMs <= 1200 {
                merged[merged.count - 1] = TranscriptEntry(
                    id: last.id, startMs: last.startMs, endMs: max(last.endMs, entry.endMs),
                    speakerId: last.speakerId, defaultSpeakerLabel: last.defaultSpeakerLabel,
                    text: last.text + " " + entry.text
                )
            } else {
                merged.append(entry)
            }
        }
        transcript = merged
    }

    private func startClock(at startedAt: ContinuousClock.Instant) {
        clockTask = Task { [weak self] in
            var lastCheck = startedAt
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                guard let self, self.phase == .recording else { return }
                let now = ContinuousClock.now
                self.elapsedSeconds = Int((self.accumulatedRecordingTime + startedAt.duration(to: now)).components.seconds)
                if self.settings.autoSummarize,
                   lastCheck.duration(to: now) >= .seconds(max(1, self.settings.summaryIntervalSeconds)) {
                    lastCheck = now
                    self.summarizeNow()
                }
            }
        }
    }

    public func stopRecording() {
        if phase == .warmingUp {
            startTask?.cancel()
            startTask = nil
            phase = .idle
            saveCurrent()
            return
        }
        guard phase == .recording, let recording = recordingSegments else { return }

        phase = .finishing
        captureEngine.stop()
        recording.stopAcceptingFrames()
        finalizeAudioRecording()
        clockTask?.cancel()
        clockTask = nil
        audioLevel = 0
        if let recordingStartedAt {
            accumulatedRecordingTime += recordingStartedAt.duration(to: .now)
            elapsedSeconds = Int(accumulatedRecordingTime.components.seconds)
        }
        recordingStartedAt = nil

        finishTask = Task { [weak self] in
            let result = await recording.finish()
            await self?.segmentTask?.value
            guard !Task.isCancelled, let self else { return }
            self.segmentTask = nil
            self.recordingSegments = nil
            if let finalSegment = result.segment, !self.enqueue(finalSegment) {
                await self.transcriptionTask?.value
                guard !Task.isCancelled else { return }
                _ = self.enqueue(finalSegment)
            }
            await self.transcriptionTask?.value
            guard !Task.isCancelled else { return }
            self.sessionTimeOffsetMs = max(
                self.sessionTimeOffsetMs + result.durationMs,
                self.transcript.last?.endMs ?? 0
            )
            self.saveCurrent()

            await self.summaryTask?.value
            guard !Task.isCancelled else { return }
            if self.settings.autoSummarize {
                self.summarizeNow()
                await self.summaryTask?.value
            }
            guard !Task.isCancelled else { return }
            self.phase = .idle
            self.finishTask = nil
            self.saveCurrent()
        }
    }

    private func finalizeAudioRecording() {
        if let url = audioRecorder.stop(keepFile: settings.saveAudioRecording) {
            savedAudioURL = url
            saveCurrent()
        }
    }

    public func summarizeNow() {
        guard summaryTask == nil, !phase.isImporting, isSummarizerConfigured else { return }
        let entries = unsummarizedEntries()
        guard !entries.isEmpty || (speakerNamesDirty && !topics.isEmpty) else { return }

        let count = transcript.count
        let tail = transcript.last
        let model = settings.codexModel
        isSummarizing = true
        summaryTask = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.summaryTask = nil
                    self?.isSummarizing = false
                    self?.inFlightRenames.removeAll()
                }
            }
            do {
                try Task.checkCancellation()
                try await self?.summarize(entries, through: count, tail: tail, model: model)
            } catch {
                if !Task.isCancelled { self?.lastError = error.localizedDescription }
            }
        }
    }

    private func unsummarizedEntries() -> [TranscriptEntry] {
        guard let summarizedTail, summarizedCount > 0, summarizedCount <= transcript.count else { return transcript }
        let currentTail = transcript[summarizedCount - 1]
        guard currentTail.id == summarizedTail.id else { return transcript }

        if currentTail.text == summarizedTail.text {
            return Array(transcript.dropFirst(summarizedCount))
        }
        // The last row may have grown while its earlier text was in flight to Codex.
        if let appendedText = currentTail.text.range(of: summarizedTail.text + " ", options: .anchored) {
            let suffix = TranscriptEntry(
                id: currentTail.id, startMs: summarizedTail.endMs, endMs: currentTail.endMs,
                speakerId: currentTail.speakerId, defaultSpeakerLabel: currentTail.defaultSpeakerLabel,
                text: String(currentTail.text[appendedText.upperBound...])
            )
            return [suffix] + transcript.dropFirst(summarizedCount)
        }
        return Array(transcript.dropFirst(summarizedCount - 1))
    }

    private func summarize(
        _ entries: [TranscriptEntry], through count: Int, tail: TranscriptEntry?, model: CodexModelOption
    ) async throws {
        inFlightRenames.removeAll()
        let revision = speakerNamesRevision
        let lines = entries.map {
            TranscriptInputLine(
                speaker: displayName(for: $0.speakerId, fallback: $0.defaultSpeakerLabel),
                timestamp: $0.formattedTimestamp, text: $0.text
            )
        }
        let patch = try await summarizationBackend.summarize(
            currentTopics: topics, newLines: lines, speakerNames: speakerNameMapping(),
            outputLanguage: settings.uiLanguage.resolved, model: model
        )
        try Task.checkCancellation()

        updatingSession = true
        applySummary(patch)
        summarizedCount = count
        summarizedTail = tail
        if speakerNamesRevision == revision { speakerNamesDirty = false }
        updatingSession = false
        saveCurrent()
    }

    private func applySummary(_ originalPatch: SummaryPatch) {
        if noteStore.topics != topics { noteStore = NoteStore(topics: topics) }
        let now = Date()
        var patch = originalPatch
        let replacements = inFlightRenames.compactMap { NoteStore.speakerLabelReplacement(from: $0.from, to: $0.to) }
        if !replacements.isEmpty {
            // Correct the text provided by the patch without touching fields that kept their current values.
            func normalize(_ text: String) -> String {
                replacements.reduce(text) { result, replace in replace(result) }
            }
            patch = SummaryPatch(operations: patch.operations.map {
                NoteOperation(action: $0.action, id: $0.id, title: $0.title.map(normalize), bullets: $0.bullets?.map(normalize))
            })
        }
        inFlightRenames.removeAll()
        let changed = noteStore.apply(patch, now: now)
        topics = noteStore.topics
        lastSummaryAt = now
        highlightTopics(changed)
    }

    private func highlightTopics(_ changed: Set<String>) {
        let currentIDs = Set(topics.map(\.id))
        recentlyUpdatedTopicIDs.formIntersection(currentIDs)
        let updatedIDs = changed.intersection(currentIDs)
        guard !updatedIDs.isEmpty else { return }
        recentlyUpdatedTopicIDs = updatedIDs
        highlightTask?.cancel()
        highlightTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) }
            catch { return }
            self?.recentlyUpdatedTopicIDs.removeAll()
            self?.highlightTask = nil
        }
    }

    public func importAudioFile(url: URL) {
        guard !phase.isActive, phase != .warmingUp else { return }
        phase = .importing(l10n.importingAudioStatus)
        lastError = nil
        let currentSettings = settings
        let model = currentSettings.codexModel
        let offset = sessionTimeOffsetMs
        let transcription = transcriptionBackend
        let preparation = launchTask
        let speakerState = speakerStateTask
        importTask = Task { [weak self] in
            let accessingFile = url.startAccessingSecurityScopedResource()
            defer { if accessingFile { url.stopAccessingSecurityScopedResource() } }
            do {
                await preparation?.value
                await speakerState?.value
                try Task.checkCancellation()
                guard let language = self?.settings.transcriptionLanguageCode else { return }
                await self?.scheduleSpeechConfiguration().value
                try Task.checkCancellation()
                let modelName = try await transcription.checkAvailability()
                try Task.checkCancellation()
                self?.parakeetModelName = modelName
                let raw: [RawTranscriptSegment]
                if let native = transcription as? UnifiedTranscriptionService {
                    raw = try await native.transcribeFile(at: url, language: language, atTimeMs: offset)
                } else {
                    raw = try await transcription.transcribeFile(at: url, language: language)
                }
                try Task.checkCancellation()
                let voiceprints = await transcription.exportVoiceprints()
                try Task.checkCancellation()
                guard let self else { return }
                self.cachedVoiceprints = voiceprints
                self.appendImportedAudio(raw)

                await self.summaryTask?.value
                try Task.checkCancellation()
                if self.settings.autoSummarize && self.isSummarizerConfigured {
                    try await self.summarizeImportedAudio(model: model)
                }
                try Task.checkCancellation()
                self.phase = .idle
            } catch {
                guard !Task.isCancelled, let self else { return }
                if error is CancellationError {
                    self.phase = .idle
                } else {
                    self.handleMissingModel(error)
                    let message = error.localizedDescription
                    self.lastError = message
                    self.phase = .error(message)
                }
            }
            if !Task.isCancelled {
                self?.importTask = nil
                self?.inFlightRenames.removeAll()
                if self?.summaryTask == nil { self?.isSummarizing = false }
            }
        }
    }

    private func appendImportedAudio(_ raw: [RawTranscriptSegment]) {
        let offset = sessionTimeOffsetMs
        let entries = reconciler.reconcile(rawSegments: raw, windowStartMs: offset, newSpeechStartMs: offset)
        updatingSession = true
        appendTranscript(entries)
        sessionTimeOffsetMs = max(offset, offset + (raw.map(\.end).max() ?? 0), transcript.last?.endMs ?? 0)
        accumulatedRecordingTime += .milliseconds(sessionTimeOffsetMs - offset)
        elapsedSeconds = Int(accumulatedRecordingTime.components.seconds)
        updatingSession = false
        saveCurrent()
    }

    private func summarizeImportedAudio(model: CodexModelOption) async throws {
        // Keep the summary checkpoint contiguous if an earlier batch was cancelled or failed.
        let entries = unsummarizedEntries()
        let transcriptSnapshot = transcript
        let batchSize = 35
        let batchCount = (entries.count + batchSize - 1) / batchSize
        let first = transcriptSnapshot.count - entries.count
        if entries.isEmpty {
            guard speakerNamesDirty, !topics.isEmpty else { return }
            phase = .importing(l10n.summarizingStatus + "…")
            isSummarizing = true
            try await summarize([], through: transcriptSnapshot.count, tail: transcriptSnapshot.last, model: model)
            return
        }

        isSummarizing = true
        for (index, start) in stride(from: 0, to: entries.count, by: batchSize).enumerated() {
            try Task.checkCancellation()
            phase = .importing(batchCount > 1
                ? l10n.summarizingBatchStatus(current: index + 1, total: batchCount)
                : l10n.summarizingStatus + "…")
            let end = min(start + batchSize, entries.count)
            let count = first + end
            try await summarize(
                Array(entries[start..<end]), through: count, tail: transcriptSnapshot[count - 1], model: model
            )
        }
    }

    public func cancelImport() {
        guard phase.isImporting else { return }
        importTask?.cancel()
        importTask = nil
        if summaryTask == nil {
            isSummarizing = false
            inFlightRenames.removeAll()
        }
        phase = .idle
    }

    private func makePersistedSession() -> PersistedSession {
        let offset = max(sessionTimeOffsetMs, transcribedThroughMs, transcript.last?.endMs ?? 0)
        return PersistedSession(
            id: sessionID, createdAt: sessionCreatedAt, transcript: transcript, topics: topics,
            speakerCustomNames: speakerCustomNames, summarizedCount: summarizedCount, summarizedTail: summarizedTail,
            sessionTimeOffsetMs: offset, elapsedSeconds: elapsedSeconds, nextSpeakerNumber: reconciler.nextSpeakerNumber,
            speakerVoiceprints: cachedVoiceprints, savedAudioPath: savedAudioURL?.path
        )
    }

    private func saveCurrent() {
        guard !updatingSession else { return }
        persistence.saveCurrent(makePersistedSession())
    }

    public func persistNowSync() {
        persistence.saveCurrentSync(makePersistedSession())
    }

    private func restore(_ session: PersistedSession, resetSpeakers: Bool = false) {
        updatingSession = true
        sessionID = session.id
        sessionCreatedAt = session.createdAt
        cachedVoiceprints = session.speakerVoiceprints
        savedAudioURL = session.savedAudioPath.map { URL(fileURLWithPath: $0) }
        let previous = speakerStateTask
        let backend = transcriptionBackend
        speakerStateTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            if resetSpeakers {
                await backend.resetSpeakerState()
            } else {
                await backend.restoreVoiceprints(session.speakerVoiceprints)
            }
        }
        transcript = session.transcript
        topics = session.topics
        noteStore = NoteStore(topics: session.topics)
        speakerCustomNames = session.speakerCustomNames
        speakerNamesDirty = !speakerCustomNames.isEmpty
        speakerNamesRevision = UUID()
        summarizedCount = session.summarizedCount
        summarizedTail = session.summarizedTail
        sessionTimeOffsetMs = session.sessionTimeOffsetMs
        transcribedThroughMs = 0
        elapsedSeconds = session.elapsedSeconds
        accumulatedRecordingTime = .seconds(elapsedSeconds)
        reconciler.reset()
        reconciler.restoreNextSpeakerNumber(session.nextSpeakerNumber)
        updatingSession = false
    }

    public func clearSession() {
        stopSessionWork()
        persistence.archiveAndClearCurrent(makePersistedSession())
        restore(PersistedSession(
            transcript: [], topics: [], speakerCustomNames: [:], summarizedCount: 0, summarizedTail: nil,
            sessionTimeOffsetMs: 0, elapsedSeconds: 0, nextSpeakerNumber: 1
        ), resetSpeakers: true)
        refreshArchivedSessions()
    }

    public func restoreArchivedSession(_ summary: SavedSessionSummary) {
        guard let session = persistence.loadSession(at: summary.url) else {
            lastError = "Could not open the saved session."
            return
        }
        stopSessionWork()
        persistence.archiveAndClearCurrent(makePersistedSession())
        restore(session)
        saveCurrent()
        refreshArchivedSessions()
    }

    private func refreshArchivedSessions() {
        historyTask?.cancel()
        historyTask = Task { [weak self, persistence] in
            let history = await persistence.archivedSessionsSnapshot()
            guard !Task.isCancelled else { return }
            self?.archivedSessions = history
            self?.historyTask = nil
        }
    }

    private func stopSessionWork() {
        if phase == .recording { captureEngine.stop() }
        recordingSegments?.stopAcceptingFrames()
        finalizeAudioRecording()
        recordingSegments = nil
        for task in [launchTask, startTask, segmentTask, transcriptionTask, summaryTask, finishTask, clockTask,
                     highlightTask, importTask] {
            task?.cancel()
        }
        launchTask = nil
        startTask = nil
        segmentTask = nil
        transcriptionTask = nil
        summaryTask = nil
        finishTask = nil
        clockTask = nil
        highlightTask = nil
        importTask = nil

        segmentQueue.removeAll()
        inFlightRenames.removeAll()
        if let recordingStartedAt {
            elapsedSeconds = Int((accumulatedRecordingTime + recordingStartedAt.duration(to: .now)).components.seconds)
        }
        recordingStartedAt = nil
        recentlyUpdatedTopicIDs.removeAll()
        audioLevel = 0
        pendingTranscriptionCount = 0
        isSummarizing = false
        lastSummaryAt = nil
        lastError = nil
        phase = .idle
    }

    public func exportMarkdown() -> String {
        NoteStore.exportMarkdown(topics: topics, transcript: transcript, speakerNames: speakerCustomNames)
    }
}
