import SwiftUI

@main
struct YoutubeToNotionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appEnv = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            Group {
                if appEnv.modelManager.isModelReady {
                    ContentView()
                        .environmentObject(appEnv)
                } else {
                    ModelDownloadView(modelManager: appEnv.modelManager)
                }
            }
            .sheet(item: Binding(
                get: { appEnv.modelManager.updateAvailable.map { UpdateToken(version: $0) } },
                set: { _ in }
            )) { token in
                ModelUpdateAlert(
                    version: token.version,
                    onUpdate: { Task { await appEnv.modelManager.updateModel() } },
                    onDismiss: { appEnv.modelManager.updateAvailable = nil }
                )
            }
            .task {
                // Detached so a slow yt-dlp update never delays model loading.
                Task.detached(priority: .background) {
                    await YtdlpBinary.updateIfNeeded()
                }
                await appEnv.modelManager.checkOnStartup()
            }
        }
        .defaultSize(width: 480, height: 600)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}  // disable Cmd+N
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let window = NSApplication.shared.windows.first {
            let size = NSSize(width: 480, height: 600)
            window.setContentSize(size)
            window.center()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

private struct UpdateToken: Identifiable {
    let id = UUID()
    let version: String
}
