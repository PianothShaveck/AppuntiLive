import AppKit
import AppuntiLiveCore
import SwiftUI

struct UpdateSheetView: View {
    @Environment(LiveSessionController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var release: AppReleaseInfo?

    var body: some View {
        let l10n = controller.l10n
        let status = controller.updateStatus
        let title = switch status {
        case .updateAvailable, .downloading, .installing: l10n.updateAvailableTitle
        default: l10n.updatesTab
        }

        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                    if let release {
                        Text("\(AppUpdater().installedVersion) → \(release.version)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let release {
                VStack(alignment: .leading, spacing: 8) {
                    Text(l10n.releaseNotesLabel).font(.headline)
                    ScrollView {
                        Text(release.releaseNotes.isEmpty ? l10n.noReleaseNotes : release.releaseNotes)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(height: 150)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            switch status {
            case .checking:
                ProgressView(l10n.checkingStatus)
                    .controlSize(.small)
            case .upToDate:
                Text(l10n.upToDateMessage)
                    .foregroundStyle(.secondary)
            case .downloading(let progress):
                ProgressView(l10n.downloadingBadge, value: progress)
            case .installing:
                ProgressView(l10n.installingStatus)
                    .progressViewStyle(.linear)
            case .failed(let detail):
                VStack(alignment: .leading, spacing: 2) {
                    Label(l10n.failedStatus, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                .help(detail)
            default:
                EmptyView()
            }

            HStack(spacing: 8) {
                if case .updateAvailable = status {
                    Button(l10n.skipVersionButton, action: controller.skipAvailableUpdate)
                }
                Spacer(minLength: 4)
                Button(release == nil ? l10n.doneButton : l10n.laterButton) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if case .failed = status {
                    Button(l10n.checkUpdatesNow) { controller.checkForUpdates(manual: true) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                } else if let release {
                    if release.zipAssetURL == nil {
                        Button(l10n.openReleasePage) { openURL(release.releasePageURL) }
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                    } else if case .updateAvailable = status {
                        Button(l10n.updateNowButton, action: controller.installAvailableUpdate)
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                            .disabled(controller.isAudioSessionBusy)
                    }
                }
            }
            .disabled(status.isApplyingUpdate)
        }
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled(status.isApplyingUpdate)
        .onChange(of: status, initial: true) { _, newStatus in
            if case .updateAvailable(let available) = newStatus { release = available }
        }
    }
}

extension UpdateCheckStatus {
    var isApplyingUpdate: Bool {
        switch self {
        case .downloading, .installing: true
        default: false
        }
    }
}
