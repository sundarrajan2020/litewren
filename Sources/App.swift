import SwiftUI

@main struct LitewrenApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var browser: Browser
    @State private var confirmClear = false

    init() {
        let b = Browser()
        _browser = StateObject(wrappedValue: b)
        AppDelegate.browser = b
    }

    var body: some Scene {
        Window("Litewren", id: "main") {
            ContentView().environmentObject(browser)
                .confirmationDialog("Clear all browsing data?", isPresented: $confirmClear) {
                    Button("Clear Data", role: .destructive) { Task { await browser.clearData() } }
                } message: { Text("This removes history, cookies and cached files, and signs you out of websites.") }
        }
        .windowStyle(.hiddenTitleBar).defaultSize(width: 1280, height: 820)
        .commands { LitewrenCommands(main: browser, confirmClear: $confirmClear) }

        WindowGroup("Private Window", id: "private") { PrivateWindow(main: browser) }
            .windowStyle(.hiddenTitleBar).defaultSize(width: 1180, height: 780)

        Settings {
            Form {
                Picker("Search engine", selection: $browser.saved.engine) { ForEach(Engine.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Put unused tabs to sleep", selection: $browser.saved.sleepMinutes) {
                    Text("After 5 minutes").tag(5); Text("After 15 minutes").tag(15); Text("After 1 hour").tag(60); Text("Never").tag(0)
                }
            }.formStyle(.grouped).frame(width: 420, height: 150)
        }
    }
}

/// Owns a private browser for as long as its window is open.
private struct PrivateWindow: View {
    @StateObject private var browser: Browser
    init(main: Browser) { _browser = StateObject(wrappedValue: Browser(privateFrom: main)) }
    var body: some View {
        ContentView().environmentObject(browser).preferredColorScheme(.dark).onDisappear { browser.shutDown() }
    }
}

/// Menu commands act on whichever window is in front.
private struct LitewrenCommands: Commands {
    @FocusedObject private var focused: Browser?
    @ObservedObject var main: Browser
    @Binding var confirmClear: Bool
    @Environment(\.openWindow) private var openWindow
    private var browser: Browser { focused ?? main }

    var body: some Commands {
            CommandGroup(replacing: .newItem) {
                Button("New Tab") { browser.newTab() }.keyboardShortcut("t")
                Button("New Private Window") { openWindow(id: "private") }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New Tab in Group") { browser.newTab(inGroup: true) }.keyboardShortcut("t", modifiers: [.command, .option])
                Button("Reopen Closed Tab") { browser.reopenClosed() }.keyboardShortcut("t", modifiers: [.command, .shift])
                Divider()
                Button("Open Address…") { browser.showCommand(.current) }.keyboardShortcut("l")
                Button("Search Tabs…") { browser.showCommand(.tabs) }.keyboardShortcut("a", modifiers: [.command, .shift])
                Divider()
                Button("Close Tab") { if let t = browser.current { browser.close(t) } else if let t = browser.ordered.last { browser.select(t) } else { NSApp.keyWindow?.performClose(nil) } }.keyboardShortcut("w")
                Button("Close All Unpinned Tabs") { browser.closeUnpinned() }.keyboardShortcut("k", modifiers: [.command, .shift])
                Button("Close Window") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {}
            CommandGroup(replacing: .printItem) { Button("Print…") { browser.current?.printPage() }.keyboardShortcut("p") }
            CommandGroup(after: .appSettings) { Button("Clear Browsing Data…") { confirmClear = true } }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Link") { browser.copyLink() }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Copy Link as Markdown") { browser.copyLink(markdown: true) }.keyboardShortcut("c", modifiers: [.command, .shift, .option])
                Divider()
                Button("Find on Page…") { browser.startFind() }.keyboardShortcut("f")
                Button("Find Next") { Task { await browser.find() } }.keyboardShortcut("g")
                Button("Find Previous") { Task { await browser.find(backwards: true) } }.keyboardShortcut("g", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .sidebar) {
                Button(browser.saved.sidebar ? "Hide Sidebar" : "Show Sidebar") { browser.focusMode = false; browser.saved.topTabs = false; browser.saved.sidebar.toggle() }.keyboardShortcut("\\")
                Button(browser.saved.topTabs ? "Show Tabs in Sidebar" : "Show Tabs on Top") { browser.focusMode = false; browser.saved.topTabs.toggle() }.keyboardShortcut("s", modifiers: [.command, .shift])
                Button(browser.focusMode ? "Leave Focus Mode" : "Focus Mode") { browser.focusMode.toggle() }.keyboardShortcut("s")
                Divider()
                Button("Reload Page") { browser.current?.reload() }.keyboardShortcut("r")
                Button("Reload Without Cache") { browser.current?.hardReload() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Zoom In") { browser.current?.zoom(1.1) }.keyboardShortcut("+")
                Button("Zoom Out") { browser.current?.zoom(1 / 1.1) }.keyboardShortcut("-")
                Button("Actual Size") { browser.current?.zoom(nil) }.keyboardShortcut("0")
                Divider()
                Button("Hide Distracting Items") { browser.picking ? browser.endPicking() : browser.startPicking() }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("History") { browser.panel = browser.panel == .history ? nil : .history }.keyboardShortcut("y")
                Button("Downloads") { browser.panel = browser.panel == .downloads ? nil : .downloads }.keyboardShortcut("j", modifiers: [.command, .shift])
                Divider()
            }
            CommandMenu("Tabs") {
                Button("Back") { browser.current?.web?.goBack() }.keyboardShortcut("[")
                Button("Forward") { browser.current?.web?.goForward() }.keyboardShortcut("]")
                Button("Back to Pinned Page") { browser.returnToPin() }.keyboardShortcut(.return).disabled(browser.pin(of: browser.current) == nil)
                Divider()
                Button("Next Tab") { browser.step(1) }.keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Previous Tab") { browser.step(-1) }.keyboardShortcut("[", modifiers: [.command, .shift])
                Divider()
                Button("New Tab Group") { browser.newGroup() }.keyboardShortcut("n", modifiers: [.command, .control])
                Button("Add to Split…  ⌃⇧=") { browser.showCommand(.split) }
                Divider()
                ForEach(1..<10) { n in Button("Tab \(n)") { browser.jump(n - 1) }.keyboardShortcut(KeyEquivalent(Character("\(n)"))) }
            }
    }
}
