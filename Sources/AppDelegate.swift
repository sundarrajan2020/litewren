import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var browser: Browser?
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    /// Before quitting, macOS asks an app for any data it promised to a pasteboard and waits for it.
    /// A finished tab drag leaves such a promise behind, which froze Litewren as it closed.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { Self.browser?.saveNow() }
        NSPasteboard(name: .drag).clearContents()
        // Everything is saved by now, so never let a leftover promise hold the app open.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2) { _exit(0) }
        return .terminateNow
    }

    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { Self.browser?.saveNow() } }
    func application(_ app: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { urls.filter { ["http", "https"].contains($0.scheme) }.forEach { Self.browser?.open($0) } }
    }
}
