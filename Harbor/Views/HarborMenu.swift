import SwiftUI

struct HarborMenu: View {
    let center: DownloadCenter
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Show Harbor") { showWindow() }
        Button("New Download…") {
            showWindow()
            center.presentAddSheet()
        }
        .disabled(!center.canAddDownloads)
        Divider()
        Button("Pause All") { center.pauseAll() }
            .disabled(!center.hasPausableDownloads)
        Button("Resume All") { center.resumeAll() }
            .disabled(!center.hasResumableDownloads)
        Divider()
        SettingsLink()
        Button("Quit Harbor") { NSApp.terminate(nil) }
    }

    private func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main-") == true }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}
