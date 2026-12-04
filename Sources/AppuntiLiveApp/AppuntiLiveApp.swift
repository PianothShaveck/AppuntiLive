import AppKit
import AppuntiLiveCore
import SwiftUI

@main
struct AppuntiLiveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var controller = LiveSessionController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(controller)
                .frame(minWidth: 440, minHeight: 420)
                .onAppear {
                    appDelegate.onWillTerminate = { [controller] in controller.persistNowSync() }
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowResizability(.contentMinSize)
        .defaultSize(width: 620, height: 680)
        .commands { SessionCommands(controller: controller, l10n: controller.l10n) }

        Settings {
            SettingsView()
                .environment(controller)
        }
    }
}

// MARK: - Commands

private struct SessionCommands: Commands {
    let controller: LiveSessionController
    let l10n: L10n

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(l10n.newSession) { controller.clearSession() }
                .keyboardShortcut("k", modifiers: .command)
        }

        CommandGroup(after: .newItem) {
            Button(l10n.importAudio) {
                AudioFileImporter.pickAndImport(controller: controller)
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(!AudioFileImporter.canImport(controller: controller))
        }

        CommandGroup(replacing: .saveItem) {
            Button(l10n.exportMarkdown) {
                MarkdownExporter.save(markdown: controller.exportMarkdown())
            }
            .keyboardShortcut("s", modifiers: .command)
        }

        CommandGroup(after: .appInfo) {
            Button(l10n.checkUpdates) { controller.checkForUpdates(manual: true) }
                .disabled(controller.updateStatus == .checking || controller.updateStatus.isApplyingUpdate)
        }

        CommandGroup(replacing: .appSettings) {
            SettingsLink { Text(l10n.settingsTitle) }
                .keyboardShortcut(",", modifiers: .command)
        }

        CommandMenu(l10n.sessionMenu) {
            Button(l10n.refreshSummary) { controller.summarizeNow() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!controller.canRefreshSummary)

            Divider()

            Button(l10n.summaryTab) { controller.selectedTab = .summary }
                .keyboardShortcut("1", modifiers: .command)
            Button(l10n.transcriptTab) { controller.selectedTab = .transcript }
                .keyboardShortcut("2", modifiers: .command)

            Divider()

            Button(l10n.setupAndModels) { controller.showSetupSheet = true }
        }
    }
}

// MARK: - App Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }
}
