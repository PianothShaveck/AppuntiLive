import AppKit
import AppuntiLiveCore
import SwiftUI
import UniformTypeIdentifiers

/// Session status and toolbar controls observe the controller in their own views.
struct ContentView: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        @Bindable var controller = controller

        ZStack {
            switch controller.selectedTab {
            case .summary:
                SummaryView()
            case .transcript:
                TranscriptView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .overlay(alignment: .bottom) {
            ErrorPill()
            ImportStatusPill()
        }
        .overlay(alignment: .bottomTrailing) { ActivityDot().padding(12) }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker(controller.l10n.sessionMenu, selection: $controller.selectedTab) {
                    ForEach(AppTab.allCases) { tab in
                        Text(tab == .summary ? controller.l10n.summaryTab : controller.l10n.transcriptTab).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            ToolbarItemGroup(placement: .primaryAction) {
                AudioDevicePickerMenu()
                SpeakersToolbarButton()
                RecordToggleButton()
                OverflowSettingsButton()
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) {
            AudioFileImporter.importDrop($0, controller: controller)
        }
        .sheet(isPresented: $controller.showSetupSheet) {
            SetupSheetView().environment(controller)
        }
        .sheet(isPresented: Binding(
            get: { controller.showUpdateSheet && !controller.showSetupSheet },
            set: { controller.showUpdateSheet = $0 }
        )) {
            UpdateSheetView().environment(controller)
        }
        .task {
            controller.onRequestTerminate = { NSApp.terminate(nil) }
            controller.prepareOnLaunch()
        }
    }
}

// MARK: - Error pill

private struct ErrorPill: View {
    @Environment(LiveSessionController.self) private var controller
    @State private var dismissed: String?

    var body: some View {
        let message = controller.phase.isImporting ? nil : controller.lastError.flatMap { $0 == dismissed ? nil : $0 }

        Group {
            if let message {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .lineLimit(2)
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { dismissed = message }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(controller.l10n.dismissMessage)
                    .help(controller.l10n.dismissMessage)
                }
                .font(.system(size: 11.5))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                .padding(.horizontal, 40)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: message)
    }
}

// MARK: - Import status

private struct ImportStatusPill: View {
    @Environment(LiveSessionController.self) private var controller

    var body: some View {
        if case .importing(let status) = controller.phase {
            HStack(spacing: 8) {
                ImportSpinner()
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(localizedStatus(status))
                    .lineLimit(1)
                Button {
                    controller.cancelImport()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.l10n.cancelImport)
                .help(controller.l10n.cancelImport)
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            .padding(.horizontal, 40)
            .padding(.bottom, 12)
        }
    }

    private func localizedStatus(_ status: String) -> String {
        let l10n = controller.l10n
        guard controller.isSummarizing else { return l10n.importingAudioStatus }
        let counts = status.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if counts.count == 2 {
            return l10n.summarizingBatchStatus(current: counts[0], total: counts[1])
        }
        return l10n.summarizingStatus
    }
}

private struct ImportSpinner: NSViewRepresentable {
    func makeNSView(context: Context) -> NSProgressIndicator {
        let indicator = NSProgressIndicator()
        indicator.style = .spinning
        indicator.controlSize = .small
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        return indicator
    }

    func updateNSView(_ view: NSProgressIndicator, context: Context) {}

    static func dismantleNSView(_ view: NSProgressIndicator, coordinator: ()) {
        view.stopAnimation(nil)
    }
}

// MARK: - Activity micro-indicator

private struct ActivityDot: View {
    @Environment(LiveSessionController.self) private var controller

    private var isBusy: Bool {
        controller.isSummarizing
            || controller.pendingTranscriptionCount > 0
            || controller.phase == .warmingUp
            || controller.phase == .finishing
    }

    var body: some View {
        Circle()
            .fill(controller.isSummarizing ? Color.accentColor : Color.secondary)
            .frame(width: 6, height: 6)
            .opacity(isBusy ? 0.8 : 0)
            .animation(.easeInOut(duration: 0.3), value: isBusy)
            .help(helpText)
            .accessibilityLabel(helpText)
            .accessibilityHidden(!isBusy)
            .allowsHitTesting(isBusy)
    }

    private var helpText: String {
        if controller.isSummarizing { return controller.l10n.summarizingStatus }
        if controller.pendingTranscriptionCount > 0 { return controller.l10n.transcribingStatus }
        if controller.phase == .warmingUp { return controller.l10n.preparingStatus }
        if controller.phase == .finishing { return controller.l10n.finishingStatus }
        return ""
    }
}
