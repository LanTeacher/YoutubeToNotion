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
            .task {
                // Detached so a slow yt-dlp update never delays model loading.
                Task.detached(priority: .background) {
                    await YtdlpBinary.updateIfNeeded()
                }
                await appEnv.modelManager.checkOnStartup()
            }
        }
        .defaultSize(width: 560, height: 640)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {}  // disable Cmd+N
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let window = NSApplication.shared.windows.first {
            let size = NSSize(width: 560, height: 640)
            window.setContentSize(size)
            window.center()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}
