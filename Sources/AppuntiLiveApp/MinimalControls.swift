import AppKit
import AppuntiLiveCore
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Record toggle

struct RecordToggleButton: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        let phase = controller.phase
        let isLive = phase == .recording
        let isBusy = phase == .warmingUp || phase == .finishing || phase.isImporting

        Button {
            controller.toggleRecording()
        } label: {
            ZStack {
                CoreAnimationLevelRing(monitor: controller.audioLevelMonitor, isActive: isLive)
                    .frame(width: 28, height: 24)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                Circle()
                    .fill(isLive ? Color.red.opacity(0.14) : Color.clear)
                    .frame(width: 22, height: 22)
                if isLive {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Color.red)
                        .frame(width: 9, height: 9)
                } else {
                    Circle()
                        .strokeBorder(.secondary, lineWidth: 1.25)
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle()
                                .fill(isBusy ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.red))
                                .frame(width: 9, height: 9)
                        )
                }
            }
            .frame(width: 28, height: 24)
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.2), value: isLive)
        }
        .disabled(isBusy)
        .accessibilityLabel(isLive ? controller.l10n.stopRecording : controller.l10n.startRecording)
        .help(isLive ? controller.l10n.stopRecording : controller.l10n.startRecording)
        .keyboardShortcut(.return, modifiers: .command)
    }
}

private struct CoreAnimationLevelRing: NSViewRepresentable {
    let monitor: AudioLevelMonitor
    let isActive: Bool

    func makeNSView(context: Context) -> RingView {
        RingView()
    }

    func updateNSView(_ view: RingView, context: Context) {
        view.update(monitor: monitor, isActive: isActive)
    }

    static func dismantleNSView(_ view: RingView, coordinator: ()) {
        view.stop()
    }

    final class RingView: NSView {
        private let ring = CAShapeLayer()
        private var monitor: AudioLevelMonitor?
        private var timer: Timer?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            ring.fillColor = nil
            ring.strokeColor = NSColor.systemRed.cgColor
            ring.lineWidth = 1.5
            ring.isHidden = true
            layer?.addSublayer(ring)
        }

        required init?(coder: NSCoder) { nil }

        isolated deinit {
            timer?.invalidate()
        }

        override func layout() {
            super.layout()
            if timer != nil { drawLevel() }
        }

        func update(monitor: AudioLevelMonitor, isActive: Bool) {
            guard isActive else {
                stop()
                return
            }
            self.monitor = monitor
            guard timer == nil else { return }

            drawLevel()
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.drawLevel() }
            }
            timer.tolerance = 0.01
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        func stop() {
            timer?.invalidate()
            timer = nil
            monitor = nil
            ring.isHidden = true
        }

        private func drawLevel() {
            guard let monitor else { return }
            let level = CGFloat(monitor.current())
            let radius = 9.5 + 1.5 * level
            let circle = CGRect(
                x: bounds.midX - radius, y: bounds.midY - radius,
                width: 2 * radius, height: 2 * radius
            )

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.frame = bounds
            ring.path = CGPath(ellipseIn: circle, transform: nil)
            ring.opacity = Float(0.25 + 0.5 * level)
            ring.isHidden = false
            CATransaction.commit()
        }
    }
}

// MARK: - Audio device menu

struct AudioDevicePickerMenu: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        let devices = controller.devices
        let selected = devices.first { $0.id == controller.selectedDeviceID }
            ?? devices.first { $0.isDefault }

        Menu {
            ForEach(devices) { device in
                Toggle(isOn: Binding(
                    get: { device.id == selected?.id },
                    set: { if $0 { controller.selectedDeviceID = device.id } }
                )) {
                    Label(device.name, systemImage: Self.icon(for: device))
                }
            }
            if !devices.isEmpty { Divider() }
            Button(controller.l10n.refreshDevices) { controller.refreshDevices() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: selected.map(Self.icon(for:)) ?? "mic")
                Text(Self.shortName(selected?.name ?? "—"))
            }
            .font(.system(size: 11.5))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(controller.phase.isActive || controller.phase == .warmingUp)
        .accessibilityLabel(controller.l10n.audioInputTooltip)
        .help(selected?.name ?? controller.l10n.audioInputTooltip)
    }

    private static func icon(for device: AudioInputDevice) -> String {
        device.isVirtual ? "waveform" : "mic"
    }

    private static func shortName(_ name: String) -> String {
        let limit = 16
        return name.count > limit ? String(name.prefix(limit - 1)) + "…" : name
    }
}

// MARK: - Overflow popover

struct OverflowSettingsButton: View {
    @Environment(LiveSessionController.self) private var controller
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 18, height: 18)
        }
        .accessibilityLabel(controller.l10n.moreTooltip)
        .help(controller.l10n.moreTooltip)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            OverflowSettingsPopover(dismiss: { isPresented = false })
        }
    }
}

struct OverflowSettingsPopover: View {
    @Environment(LiveSessionController.self) private var controller
    @Environment(\.openSettings) private var openSettings
    @State private var confirmsAudioDeletion = false

    let dismiss: () -> Void

    var body: some View {
        @Bindable var controller = controller
        let l10n = controller.l10n

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                action(l10n.importAudio, icon: "waveform", shortcut: "⌘O") {
                    AudioFileImporter.pickAndImport(controller: controller)
                }
                .disabled(!AudioFileImporter.canImport(controller: controller))
                action(l10n.refreshSummary, icon: "arrow.clockwise", shortcut: "⌘R") {
                    controller.summarizeNow()
                }
                .disabled(!controller.canRefreshSummary)
                action(l10n.exportMarkdown, icon: "square.and.arrow.up", shortcut: "⌘S") {
                    MarkdownExporter.save(markdown: controller.exportMarkdown())
                }
                action(l10n.newSession, icon: "plus", shortcut: "⌘K") {
                    controller.clearSession()
                }

                if !controller.archivedSessions.isEmpty {
                    Menu {
                        ForEach(controller.archivedSessions.sorted(by: { $0.updatedAt > $1.updatedAt })) { summary in
                            let date = summary.updatedAt.formatted(
                                .dateTime.year().month(.abbreviated).day().hour().minute()
                                    .locale(Locale(identifier: l10n.lang.rawValue))
                            )
                            Button("\(date) · \(summary.title)") {
                                dismiss()
                                controller.restoreArchivedSession(summary)
                            }
                        }
                    } label: {
                        HoverRow(
                            label: rowLabel(l10n.savedSessions, icon: "archivebox", systemTrailingIcon: "chevron.right"),
                            isPressed: false
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .disabled(controller.isAudioSessionBusy)
                }
            }
            .padding(6)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Toggle(l10n.saveAudioRecording, isOn: $controller.settings.saveAudioRecording)
                    .onChange(of: controller.settings.saveAudioRecording) { _, _ in controller.saveSettings() }
                    .disabled(controller.isAudioSessionBusy)
                    .help(controller.settings.speechEngine == .macWhisperCLI
                          ? l10n.macWhisperAudioHint : l10n.saveAudioHint)

                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        Text(l10n.transcriptionEngineLabel)
                            .foregroundStyle(.secondary)
                        SpeechEnginePicker(compact: true)
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    if controller.settings.speechEngine == .macWhisperCLI {
                        GridRow {
                            Text(l10n.macWhisperModelLabel)
                                .foregroundStyle(.secondary)
                            MacWhisperModelPicker(compact: true)
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    GridRow {
                        Text(l10n.transcriptionLanguageLabel)
                            .foregroundStyle(.secondary)
                        AudioLanguagePicker()
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .font(.system(size: 12))
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if let url = controller.savedAudioURL {
                VStack(alignment: .leading, spacing: 2) {
                    action(l10n.revealSavedAudio, icon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    row(l10n.deleteSavedAudio, icon: "trash", shortcut: nil) {
                        confirmsAudioDeletion = true
                    }
                    .disabled(controller.isAudioSessionBusy)
                    .confirmationDialog(l10n.deleteSavedAudio, isPresented: $confirmsAudioDeletion, titleVisibility: .visible) {
                        Button(l10n.deleteSavedAudio, role: .destructive) {
                            controller.deleteSavedAudio()
                        }
                        Button(l10n.cancelButton, role: .cancel) {}
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }

            Divider()

            VStack(alignment: .leading, spacing: 2) {
                action(l10n.setupAndModels, icon: "cpu") {
                    controller.showSetupSheet = true
                }
                action(l10n.settingsTitle, icon: "gearshape", shortcut: "⌘,") {
                    openSettings()
                }
            }
            .padding(6)

            Divider()

            ActiveSpeechEngineStatus(dismiss: dismiss)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
        .frame(width: 316)
    }

    private func action(
        _ title: String,
        icon: String,
        shortcut: String? = nil,
        perform: @escaping () -> Void
    ) -> some View {
        row(title, icon: icon, shortcut: shortcut) {
            dismiss()
            perform()
        }
    }

    private func row(
        _ title: String,
        icon: String,
        shortcut: String?,
        perform: @escaping () -> Void
    ) -> some View {
        Button {
            perform()
        } label: {
            rowLabel(title, icon: icon, shortcut: shortcut)
        }
        .buttonStyle(MenuRowButtonStyle())
    }

    private func rowLabel(
        _ title: String,
        icon: String,
        shortcut: String? = nil,
        systemTrailingIcon: String? = nil
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let shortcut {
                Text(shortcut)
                    .foregroundStyle(.tertiary)
            } else if let systemTrailingIcon {
                Image(systemName: systemTrailingIcon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct ActiveSpeechEngineStatus: View {
    @Environment(LiveSessionController.self) private var controller
    let dismiss: () -> Void

    var body: some View {
        let ready = controller.isActiveEngineReady
        Group {
            if ready {
                status(ready: true)
                    .accessibilityValue(controller.l10n.installedBadge)
            } else {
                Button {
                    dismiss()
                    controller.showSetupSheet = true
                } label: {
                    status(ready: false)
                }
                .buttonStyle(.plain)
                .help(controller.l10n.setupAndModels)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func status(ready: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(ready ? Color.green : Color.orange)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(controller.settings.speechEngine == .macWhisperCLI
                 ? controller.l10n.engineName(.macWhisperCLI) : controller.activeEngineLabel)
                .lineLimit(1)
        }
    }
}

private struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct HoverRow<Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    let label: Label
    let isPressed: Bool
    @State private var isHovered = false

    var body: some View {
        label
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(isPressed ? 0.12 : (isHovered && isEnabled ? 0.07 : 0)))
            )
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Audio import

@MainActor
enum AudioFileImporter {
    static let supportedTypes: [UTType] = [.audio, .mpeg4Movie, .quickTimeMovie, .movie]
        + ["m4a", "mp3", "wav", "aac", "aiff", "flac", "ogg", "mp4", "mov", "webm"]
            .compactMap { UTType(filenameExtension: $0) }

    static func canImport(controller: LiveSessionController) -> Bool {
        !controller.phase.isActive && controller.phase != .warmingUp
    }

    static func pickAndImport(controller: LiveSessionController) {
        guard canImport(controller: controller) else { return }

        let panel = NSOpenPanel()
        panel.allowedContentTypes = supportedTypes
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              canImport(controller: controller) else { return }
        controller.importAudioFile(url: url)
    }

    static func importDrop(_ providers: [NSItemProvider], controller: LiveSessionController) -> Bool {
        let identifier = UTType.fileURL.identifier
        guard canImport(controller: controller),
              let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(identifier) }) else {
            return false
        }

        provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url, url.isFileURL else { return }

            Task { @MainActor in
                guard canImport(controller: controller), supportsDroppedFile(url) else { return }
                controller.importAudioFile(url: url)
            }
        }
        return true
    }

    private static func supportsDroppedFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey]),
              values.isDirectory == false else { return false }
        let extensionType = UTType(filenameExtension: url.pathExtension)
        return [values.contentType, extensionType].compactMap { $0 }.contains { type in
            supportedTypes.contains { type.conforms(to: $0) }
        }
    }
}

// MARK: - Markdown export

@MainActor
enum MarkdownExporter {
    static func save(markdown: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = defaultFileName()

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private static func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "Appunti-\(formatter.string(from: Date())).md"
    }
}
