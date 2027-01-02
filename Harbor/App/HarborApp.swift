import SwiftUI

@main
struct HarborApp: App {
    @NSApplicationDelegateAdaptor(HarborAppDelegate.self) private var appDelegate
    @State private var settings: AppSettingsStore
    @State private var center: DownloadCenter
    @State private var commandLine: CLIController
    @StateObject private var updater: AppUpdater

    init() {
        HarborBrowserBridge.registerIfNeeded()
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "settingsWindowSizeReset") {
            defaults.removeObject(forKey: "NSWindow Frame com_apple_SwiftUI_Settings_window")
            defaults.set(true, forKey: "settingsWindowSizeReset")
        }
        let settings = AppSettingsStore(userDefaults: HarborTestRuntime.userDefaults)
        _settings = State(initialValue: settings)
        let center = DownloadCenter(
            settings: settings,
            directRecoveryDirectoryURL: settings.directDownloadRecoveryURL,
            completedHandoffDirectoryURL: settings.completedHandoffStagingURL,
            storageLocations: DownloadStorageLocations()
        )
        _center = State(initialValue: center)
        let commandLine = CLIController(center: center, settings: settings)
        _commandLine = State(initialValue: commandLine)
        _updater = StateObject(wrappedValue: AppUpdater(
            checksForUpdatesOnLaunch: HarborTestRuntime.disablesAutomaticUpdateCheck == false,
            startsUpdater: !HarborApplicationSupport.isRunningUnitTests && !HarborTestRuntime.isUITesting
        ))
        appDelegate.center = center
        appDelegate.startServices = {
            commandLine.updateAccess()
            center.installExternalOpenHandlerIfNeeded()
            if !HarborTestRuntime.isUITesting {
                AgentSkillInstaller().updateOwnedCommand(from: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/harbor"))
            }
            Task { await center.initializeIfNeeded() }
        }
    }

    var body: some Scene {
        WindowGroup("Harbor", id: "main") {
            RootView(center: center, settings: settings)
                .modifier(HarborAppearance(appearance: settings.appearance))
                .frame(minWidth: 900, minHeight: 560)
                .defaultAppStorage(HarborTestRuntime.userDefaults)
                .background(CLISettingsBridge(controller: commandLine))
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .task {
                    appDelegate.center = center

                    guard HarborApplicationSupport.isRunningUnitTests == false else {
                        return
                    }

                    center.installExternalOpenHandlerIfNeeded()
                    appDelegate.dockProgress.start(center: center)
                    await center.initializeIfNeeded()
                }
        }
        .handlesExternalEvents(matching: ["*"])
        .restorationBehavior(HarborTestRuntime.isUITesting ? .disabled : .automatic)
        .defaultSize(width: 1_040, height: 680)
        .defaultPosition(.center)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .commands {
            DownloadCommands(center: center, updater: updater)
        }

        MenuBarExtra(isInserted: Binding(
            get: { settings.showsMenuBarItem },
            set: { settings.showsMenuBarItem = $0 }
        )) {
            HarborMenu(center: center)
        } label: {
            if center.hasActiveDownloads {
                Text("↓ \(DownloadFormatting.throughputString(center.totalDownloadSpeed))  ↑ \(DownloadFormatting.throughputString(center.totalUploadSpeed))")
            } else {
                Image(systemName: "arrow.down.circle").accessibilityLabel("Harbor")
            }
        }

        Settings {
            SettingsView(settings: settings, updater: updater)
                .modifier(HarborAppearance(appearance: settings.appearance))
                .defaultAppStorage(HarborTestRuntime.userDefaults)
        }
        .defaultSize(width: 600, height: 520)
        .windowResizability(.contentSize)
    }
}

private struct CLISettingsBridge: View {
    let controller: CLIController
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Color.clear.frame(width: 0, height: 0).onAppear {
            controller.showSettings = { pane in
                HarborTestRuntime.userDefaults.set(pane, forKey: "settings.selectedPane")
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}
