import SwiftUI
import WebKit

struct HiddenRule: Codable, Equatable { var selector: String; var path: String? }
struct Visit: Codable, Hashable { var url: URL; var title: String; var date: Date }
struct SavedTab: Codable { var id: UUID?; var url: URL; var title: String; var pin: UUID?; var group: UUID? }
struct TabGroup: Codable, Equatable, Identifiable { var id = UUID(); var name: String; var collapsed = false; var color: Int? }

/// Tabs shown side by side. Selecting any one of them shows them all.
struct Split: Codable, Equatable { var tabs: [UUID]; var weights: [Double]; var minimized: Set<UUID> = [] }

struct Pin: Codable, Hashable, Identifiable {
    var id = UUID(), url: URL, title: String
    init(url: URL, title: String) { self.url = url; self.title = title }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        url = try c.decode(URL.self, forKey: .url)
        title = try c.decode(String.self, forKey: .title)
    }
}

enum Engine: String, Codable, CaseIterable, Identifiable {
    case duckduckgo = "DuckDuckGo", google = "Google", bing = "Bing", ecosia = "Ecosia"
    var id: String { rawValue }
    func url(_ q: String) -> URL {
        let base = switch self {
        case .duckduckgo: "https://duckduckgo.com/"
        case .google: "https://www.google.com/search"
        case .bing: "https://www.bing.com/search"
        case .ecosia: "https://www.ecosia.org/search"
        }
        var c = URLComponents(string: base)!
        c.queryItems = [URLQueryItem(name: "q", value: q)]
        // URLComponents leaves "+" alone, which servers read as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }
}

struct Saved: Codable {
    var tabs: [SavedTab] = []
    var current = 0
    var pins: [Pin] = []
    var groups: [TabGroup] = []
    var splits: [Split] = []
    var hidden: [String: [HiddenRule]] = [:]
    var paused: Set<String> = []
    var blockAds = true, blockTrackers = true, hideCookies = true
    var engine = Engine.google
    var version = 1
    var sleepMinutes = 15
    var sidebar = true, topTabs = false
    var sidebarWidth = 228.0

    init() {}
    /// Every field is optional on disk, so files from older versions still load.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ into: inout T) { if let v = try? c.decodeIfPresent(T.self, forKey: k) { into = v } }
        get(.tabs, &tabs); get(.current, &current); get(.pins, &pins); get(.groups, &groups); get(.splits, &splits)
        get(.hidden, &hidden); get(.paused, &paused); get(.blockAds, &blockAds); get(.blockTrackers, &blockTrackers)
        get(.hideCookies, &hideCookies); get(.engine, &engine); get(.sleepMinutes, &sleepMinutes)
        get(.sidebar, &sidebar); get(.topTabs, &topTabs); get(.sidebarWidth, &sidebarWidth)
        // DuckDuckGo was the first default; Google is now.
        version = 0
        get(.version, &version)
        if version < 1 { if engine == .duckduckgo { engine = .google }; version = 1 }
    }
}

func siteKey(_ url: URL?) -> String? {
    guard let h = url?.host()?.lowercased(), !h.isEmpty else { return nil }
    return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
}

/// Identifies a page however its address is written: http or https, "www." or not, trailing slash or not.
/// Fragments only count when a site uses them as addresses, as in "#/settings".
func pageKey(_ url: URL?) -> String? {
    guard let url, let site = siteKey(url) else { return nil }
    var path = url.path(percentEncoded: true)
    while path.hasSuffix("/") { path.removeLast() }
    let port = url.port.flatMap { $0 == 80 || $0 == 443 ? nil : ":\($0)" } ?? ""
    let query = url.query(percentEncoded: true).flatMap { $0.isEmpty ? nil : "?" + $0 } ?? ""
    let route = url.fragment(percentEncoded: true).flatMap { $0.contains("/") ? "#" + $0 : nil } ?? ""
    return site + port + path + query + route
}

/// Turns typed text into an address, or nil when it should be a search.
func address(from raw: String) -> URL? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return nil }
    if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") {
        guard let u = URL(string: s), u.host() != nil else { return nil }
        return u
    }
    guard !s.contains("@"), let u = URL(string: "https://" + s), let host = u.host() else { return nil }
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    let ip = parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    if host == "localhost" || ip { return URL(string: "http://" + s) }
    guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty }), let tld = parts.last, tld.count > 1,
          tld.hasPrefix("xn--") || tld.allSatisfy(\.isLetter) else { return nil }
    return u
}

enum CommandMode { case current, newTab, split, tabs }
enum Panel { case history, downloads }

@MainActor final class Browser: ObservableObject {
    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var currentID: UUID?
    @Published var saved: Saved {
        didSet {
            if oldValue.sidebar != saved.sidebar || oldValue.topTabs != saved.topTabs { settle() }
            scheduleSave()
        }
    }
    @Published private(set) var history: [Visit] = []
    @Published var commandOpen = false
    @Published var commandText = ""
    @Published private(set) var mode = CommandMode.newTab
    @Published var picking = false
    @Published var panel: Panel?
    @Published var focusMode = false { didSet { if oldValue != focusMode { settle() } } }
    /// True while the window layout is animating; pages hold still until it ends.
    private(set) var settling = false
    private var settleTask: Task<Void, Never>?
    @Published var renaming: UUID?
    @Published var selection: Set<UUID> = []
    @Published var finding = false
    @Published var findText = ""
    @Published private(set) var findMissing = false
    @Published private(set) var switcher: [UUID] = []
    @Published private(set) var switcherIndex = 0
    @Published private(set) var dragging = false
    @Published var notice: String?
    @Published private(set) var focusRequest = 0
    @Published private var icons: [String: NSImage] = [:]
    let downloads = Downloads()
    /// Private windows keep everything in memory and never touch the disk.
    let isPrivate: Bool
    let dataStore: WKWebsiteDataStore
    let session: URLSession
    weak var window: NSWindow?
    var dragged: Dragged?

    private struct Closed { let tab: SavedTab, state: Any?, index: Int }
    private var closed: [Closed] = []
    private var recent: [UUID] = []
    private var pendingGroup: UUID?
    private let folder: URL
    private var saveTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var timer: Timer?
    private var keys: Any?
    private var pressure: DispatchSourceMemoryPressure?
    private var beforePicking: (site: String, rules: [HiddenRule]?)?
    private var ready = false

    /// The app was first called Drift. Its data is copied once, and the original is left alone.
    static func dataFolder(in base: URL) -> URL {
        let files = FileManager.default
        let new = base.appending(path: "Litewren"), old = base.appending(path: "Drift"), part = base.appending(path: "Litewren.partial")
        if !files.fileExists(atPath: new.path), files.fileExists(atPath: old.appending(path: "state.json").path) {
            // Copied beside its final place first, so an interrupted copy is never mistaken for a whole one.
            try? files.removeItem(at: part)
            if (try? files.copyItem(at: old, to: part)) != nil { try? files.moveItem(at: part, to: new) }
        }
        return new
    }

    init(folder: URL? = nil) {
        let dir = folder ?? Self.dataFolder(in: .applicationSupportDirectory)
        self.folder = dir
        isPrivate = false
        dataStore = .default()
        session = .shared
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func load<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
            guard let d = try? Data(contentsOf: dir.appending(path: name)) else { return nil }
            return try? JSONDecoder().decode(type, from: d)
        }
        saved = load("state.json", Saved.self) ?? Saved()
        history = load("history.json", [Visit].self) ?? []
        tabs = saved.tabs.map { Tab(saved: $0, browser: self) }
        currentID = tabs.indices.contains(saved.current) ? tabs[saved.current].id : tabs.first?.id
        recent = currentID.map { [$0] } ?? []
        mergePins()
        tidy()
        loadIcons()
        downloads.say = { [weak self] in self?.say($0) }
    }

    /// A private window: the same settings as the main one, with no tabs, pins or history.
    init(privateFrom main: Browser) {
        folder = main.folder
        isPrivate = true
        dataStore = .nonPersistent()
        session = URLSession(configuration: .ephemeral)
        var s = main.saved
        s.tabs = []; s.pins = []; s.groups = []; s.splits = []; s.current = 0
        saved = s
        downloads.say = { [weak self] in self?.say($0) }
    }

    /// Ends a private window: stops its pages and drops all it knew.
    func shutDown() {
        timer?.invalidate()
        pressure?.cancel()
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        ready = false
        tabs.forEach { $0.discard() }
        tabs = []; currentID = nil; closed = []; recent = []; history = []; icons = [:]
        session.invalidateAndCancel()
    }

    func start() async {
        guard !ready else { return }
        await Blocker.shared.prepare()
        ready = true
        visible.forEach { $0.wake() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.sleepIdleTabs() }
        }
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        p.setEventHandler { [weak self] in Task { @MainActor in await self?.sleepHidden(before: .now) } }
        p.activate()
        pressure = p
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            // Local monitors always run on the main thread.
            nonisolated(unsafe) let e = event
            return MainActor.assumeIsolated { self?.handle(e) == true } ? nil : event
        }
    }

    /// Shortcuts that menus cannot express: hold-Control tab switching, and Control-Shift-equals.
    private func handle(_ e: NSEvent) -> Bool {
        guard let window, window.isKeyWindow else { return false }
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if e.type == .flagsChanged { if !switcher.isEmpty, !mods.contains(.control) { commitSwitcher() }; return false }
        if e.keyCode == 48, mods == .control || mods == [.control, .shift] { stepSwitcher(mods.contains(.shift) ? -1 : 1); return true }
        if e.keyCode == 24, mods == [.control, .shift] { showCommand(.split); return true }
        if e.keyCode == 53, !switcher.isEmpty { switcher = []; return true }
        if e.keyCode == 53, panel != nil { panel = nil; return true }
        return false
    }

    private func settle() {
        settling = true
        settleTask?.cancel()
        settleTask = Task {
            try? await Task.sleep(for: .milliseconds(480))
            if Task.isCancelled { return }
            settling = false
            for t in visible { (t.web?.superview as? PageContainer)?.fit() }
        }
    }

    /// Changes whenever tabs are added, removed, moved or selected, to drive one shared animation.
    var arrangement: [UUID?] {
        var out: [UUID?] = [currentID]
        for t in tabs { out += [t.id, t.groupID, t.pinID] }
        for p in saved.pins { out.append(p.id) }
        for s in saved.splits { out.append(nil); for t in s.tabs { out.append(t) } }
        return out
    }

    // MARK: Lookup

    func tab(_ id: UUID?) -> Tab? { tabs.first { $0.id == id } }
    var current: Tab? { tab(currentID) }
    func split(of id: UUID?) -> Split? { id.flatMap { id in saved.splits.first { $0.tabs.contains(id) } } }
    /// Every tab on screen: the current one, or all panes of its split.
    var visible: [Tab] { split(of: currentID)?.tabs.compactMap(tab) ?? current.map { [$0] } ?? [] }
    func openTab(for pin: Pin) -> Tab? { tabs.first { $0.pinID == pin.id } }
    func pin(of tab: Tab?) -> Pin? { tab?.pinID.flatMap { id in saved.pins.first { $0.id == id } } }
    func tabs(in group: UUID?) -> [Tab] { tabs.filter { $0.pinID == nil && $0.groupID == group } }
    /// Tabs in the order the sidebar shows them.
    var ordered: [Tab] { saved.pins.compactMap(openTab) + saved.groups.flatMap { tabs(in: $0.id) } + tabs(in: nil) }

    /// Drops references to things that no longer exist.
    private func tidy() {
        let ids = Set(tabs.map(\.id)), pins = Set(saved.pins.map(\.id)), groups = Set(saved.groups.map(\.id))
        for t in tabs {
            if let p = t.pinID, !pins.contains(p) { t.pinID = nil }
            if let g = t.groupID, !groups.contains(g) { t.groupID = nil }
        }
        let kept = saved.groups.filter { g in tabs.contains { $0.groupID == g.id && $0.pinID == nil } }
        if kept != saved.groups { saved.groups = kept }
        let splits = saved.splits.filter { $0.tabs.count > 1 && $0.weights.count == $0.tabs.count && $0.tabs.allSatisfy(ids.contains) }
        if splits != saved.splits { saved.splits = splits }
        recent.removeAll { !ids.contains($0) }
        selection.formIntersection(ids)
        objectWillChange.send()
        scheduleSave()
    }

    // MARK: Tabs

    @discardableResult func open(_ url: URL, background: Bool = false) -> Tab {
        let tab = Tab(url: url, title: siteKey(url) ?? "New Tab", browser: self)
        tab.groupID = pendingGroup ?? (current?.pinID == nil ? current?.groupID : nil)
        pendingGroup = nil
        insert(tab)
        if background { if ready { tab.wake() } } else { select(tab) }
        return tab
    }

    func insert(_ tab: Tab) {
        let i = tabs.firstIndex { $0.id == currentID }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: i)
        scheduleSave()
    }

    func select(_ tab: Tab) {
        if tab.id != currentID { endPicking(); closeFind() }
        visible.forEach { $0.lastActive = .now }
        pendingGroup = nil
        selection = []
        currentID = tab.id
        if let i = saved.splits.firstIndex(where: { $0.minimized.contains(tab.id) }) { saved.splits[i].minimized.remove(tab.id) }
        recent.removeAll { $0 == tab.id }
        recent.insert(tab.id, at: 0)
        for t in visible { t.lastActive = .now; if ready { t.wake() } }
        scheduleSave()
    }

    func close(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let wasCurrent = tab.id == currentID
        if wasCurrent { endPicking(); closeFind() }
        closed.append(Closed(tab: tab.saved, state: tab.state, index: i))
        if closed.count > 20 { closed.removeFirst() }
        let sibling = split(of: tab.id)?.tabs.first { $0 != tab.id }
        removeFromSplit(tab.id)
        tabs.remove(at: i)
        recent.removeAll { $0 == tab.id }
        if wasCurrent {
            currentID = nil
            if let next = self.tab(sibling) ?? self.tab(recent.first) ?? (tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)]) { select(next) }
            else { newTab() }
        }
        // Clean up after the next tab is on screen, so closing feels instant.
        tab.discard()
        tidy()
    }

    func closeUnpinned() {
        let doomed = tabs.filter { $0.pinID == nil }
        guard !doomed.isEmpty else { return }
        if let c = current, c.pinID == nil { newTab() }
        for t in doomed { close(t) }
        say("Closed \(doomed.count) tab\(doomed.count == 1 ? "" : "s") · ⇧⌘T brings them back")
    }

    func reopenClosed() {
        guard let c = closed.popLast() else { return }
        var s = c.tab
        if let p = s.pin, tabs.contains(where: { $0.pinID == p }) || !saved.pins.contains(where: { $0.id == p }) { s.pin = nil }
        let tab = Tab(saved: s, browser: self)
        tab.state = c.state
        tabs.insert(tab, at: min(c.index, tabs.count))
        tidy()
        select(tab)
    }

    func step(_ by: Int) {
        let list = ordered
        guard let i = list.firstIndex(where: { $0.id == currentID }) else {
            if let t = by > 0 ? list.first : list.last { select(t) }
            return
        }
        select(list[(i + by + list.count) % list.count])
    }

    /// Command-number: pinned tabs first, then the rest of the sidebar.
    func jump(_ n: Int) {
        if n < saved.pins.count { return openPin(saved.pins[n]) }
        let rest = ordered.filter { $0.pinID == nil }, i = n - saved.pins.count
        if rest.indices.contains(i) { select(rest[i]) }
    }

    func sleepIdleTabs() async {
        guard saved.sleepMinutes > 0 else { return }
        await sleepHidden(before: Date.now.addingTimeInterval(-Double(saved.sleepMinutes) * 60))
    }

    /// Frees every hidden tab last used before a date. Also runs when macOS is short of memory.
    func sleepHidden(before limit: Date) async {
        for tab in tabs where tab.web != nil && tab.lastActive < limit && !visible.contains(where: { $0.id == tab.id }) {
            if await !tab.isBusy(), !visible.contains(where: { $0.id == tab.id }) { tab.sleep() }
        }
    }

    // MARK: Recent-tab switcher

    func stepSwitcher(_ by: Int) {
        if switcher.isEmpty {
            let list = Array(recent.filter { tab($0) != nil }.prefix(5))
            guard list.count > (currentID == nil ? 0 : 1) else { return }
            switcher = list
            switcherIndex = currentID == nil ? (by > 0 ? -1 : 0) : 0
        }
        switcherIndex = (switcherIndex + by + switcher.count) % switcher.count
    }

    func commitSwitcher() {
        let id = switcher.indices.contains(switcherIndex) ? switcher[switcherIndex] : nil
        switcher = []
        if let t = tab(id) { select(t) }
    }

    // MARK: Splits

    /// Puts a tab beside another one. Four panes at most.
    @discardableResult func addToSplit(_ tab: Tab, beside target: Tab, right: Bool = true) -> Bool {
        guard tab.id != target.id else { return false }
        if split(of: target.id)?.tabs.contains(tab.id) != true, (split(of: target.id)?.tabs.count ?? 0) >= 4 { say("A split holds up to four tabs"); return false }
        removeFromSplit(tab.id)
        if let s = saved.splits.firstIndex(where: { $0.tabs.contains(target.id) }), let i = saved.splits[s].tabs.firstIndex(of: target.id) {
            let average = saved.splits[s].weights.reduce(0, +) / Double(saved.splits[s].weights.count)
            saved.splits[s].tabs.insert(tab.id, at: right ? i + 1 : i)
            saved.splits[s].weights.insert(average, at: right ? i + 1 : i)
        } else {
            saved.splits.append(Split(tabs: right ? [target.id, tab.id] : [tab.id, target.id], weights: [1, 1]))
        }
        if tab.pinID == nil, target.pinID == nil { tab.groupID = target.groupID; move(tab, before: target, after: right) }
        select(tab)
        tidy()
        return true
    }

    /// Takes a pane out and keeps showing the others. The tab itself stays open in the sidebar.
    func leaveSplit(_ id: UUID) {
        let rest = split(of: id)?.tabs.filter { $0 != id } ?? []
        let next = rest.first { split(of: id)?.minimized.contains($0) != true } ?? rest.first
        removeFromSplit(id)
        if id == currentID, let t = tab(next) { select(t) }
    }

    func removeFromSplit(_ id: UUID) {
        guard let s = saved.splits.firstIndex(where: { $0.tabs.contains(id) }), let i = saved.splits[s].tabs.firstIndex(of: id) else { return }
        saved.splits[s].tabs.remove(at: i)
        saved.splits[s].weights.remove(at: i)
        saved.splits[s].minimized.remove(id)
        if saved.splits[s].tabs.count < 2 { saved.splits.remove(at: s) }
    }

    func minimize(_ id: UUID) {
        guard let s = saved.splits.firstIndex(where: { $0.tabs.contains(id) }) else { return }
        let open = saved.splits[s].tabs.filter { $0 != id && !saved.splits[s].minimized.contains($0) }
        guard let next = tab(open.first) else { return }
        saved.splits[s].minimized.insert(id)
        if id == currentID { select(next) }
    }

    func resizeSplit(_ index: Int, weights: [Double]) {
        guard let s = saved.splits.firstIndex(where: { $0.tabs.contains(currentID ?? UUID()) }), saved.splits[s].weights.count == weights.count,
              weights[index] > 0, weights[index + 1] > 0 else { return }
        saved.splits[s].weights = weights
    }

    // MARK: Groups

    /// Groups the Command-clicked tabs, or just the current one.
    func newGroup() {
        let ids = selection.isEmpty ? Set([currentID].compactMap { $0 }) : selection
        let members = tabs.filter { ids.contains($0.id) && $0.pinID == nil }
        guard !members.isEmpty else { return }
        let g = TabGroup(name: "New Group")
        saved.groups.append(g)
        members.forEach { $0.groupID = g.id }
        selection = []
        renaming = g.id
        tidy()
    }

    func rename(_ id: UUID, _ name: String) {
        renaming = nil
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty, let i = saved.groups.firstIndex(where: { $0.id == id }) { saved.groups[i].name = n }
    }

    func setColor(_ color: Int, of group: TabGroup) {
        if let i = saved.groups.firstIndex(where: { $0.id == group.id }) { saved.groups[i].color = color }
    }

    func toggle(_ group: TabGroup) {
        if let i = saved.groups.firstIndex(where: { $0.id == group.id }) { saved.groups[i].collapsed.toggle() }
    }

    func ungroup(_ group: TabGroup) { tabs(in: group.id).forEach { $0.groupID = nil }; tidy() }
    func closeGroup(_ group: TabGroup) { tabs(in: group.id).forEach(close) }

    // MARK: Command bar

    /// Shows the new tab page. A real tab is only created once there is somewhere to go.
    func newTab(inGroup: Bool = false) {
        endPicking()
        closeFind()
        visible.forEach { $0.lastActive = .now }
        pendingGroup = inGroup && current?.pinID == nil ? current?.groupID : nil
        commandOpen = false
        mode = .newTab
        commandText = ""
        currentID = nil
        focusRequest += 1
    }

    func showCommand(_ m: CommandMode) {
        if m == .newTab || (current == nil && m != .tabs) { return newTab() }
        endPicking()
        panel = nil
        mode = m
        commandText = m == .current ? current?.url.absoluteString ?? "" : ""
        commandOpen = true
        focusRequest += 1
    }

    func go(_ url: URL) {
        commandOpen = false
        switch mode {
        case .current where current != nil: current?.load(url)
        case .split where current != nil: openInSplit(url)
        default: open(url)
        }
    }

    /// Picks an open tab from the command bar: switch to it, or add it to the split.
    func choose(_ tab: Tab) {
        commandOpen = false
        if mode == .split, let c = current { addToSplit(tab, beside: c) } else { select(tab) }
    }

    func openInSplit(_ url: URL) {
        guard let c = current else { open(url); return }
        let tab = Tab(url: url, title: siteKey(url) ?? "New Tab", browser: self)
        insert(tab)
        if !addToSplit(tab, beside: c) { select(tab) }
    }

    func submit(_ text: String, search: Bool = false) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        go((search ? nil : address(from: t)) ?? saved.engine.url(t))
    }

    // MARK: Find

    func startFind() {
        guard current?.web != nil else { return }
        endPicking()
        finding = true
        focusRequest += 1
    }

    @discardableResult func find(backwards: Bool = false) async -> Bool {
        guard let web = current?.web, !findText.isEmpty else { findMissing = false; return false }
        let c = WKFindConfiguration()
        c.backwards = backwards
        let found = (try? await web.find(findText, configuration: c))?.matchFound ?? false
        findMissing = !found
        return found
    }

    func closeFind() {
        guard finding else { return }
        finding = false
        findMissing = false
        current?.run("getSelection().removeAllRanges()")
        if let w = current?.web { w.window?.makeFirstResponder(w) }
    }

    func copyLink(markdown: Bool = false) {
        guard let t = current else { return }
        let title = t.title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown ? "[\(title)](\(t.url.absoluteString))" : t.url.absoluteString, forType: .string)
        say(markdown ? "Copied as Markdown" : "Link copied")
    }

    // MARK: Hiding items

    func startPicking() {
        commandOpen = false
        guard let tab = current, tab.web != nil, tab.failure == nil, siteKey(tab.url) != nil else { return }
        picking = true
        beforePicking = siteKey(tab.url).map { ($0, saved.hidden[$0]) }
        tab.run("__litewren.start()")
        tab.web?.window?.makeFirstResponder(tab.web)
    }

    /// Puts back whatever was hidden since picking started.
    func cancelPicking() {
        guard picking, let b = beforePicking else { return }
        endPicking()
        saved.hidden[b.site] = b.rules
        refreshHidden(b.site)
    }

    func endPicking() {
        guard picking else { return }
        picking = false
        current?.run("__litewren.stop()")
    }

    func hiddenRules(_ url: URL?) -> [HiddenRule] { siteKey(url).flatMap { saved.hidden[$0] } ?? [] }

    func addHidden(_ rule: HiddenRule, for url: URL?) {
        guard let key = siteKey(url), !hiddenRules(url).contains(rule) else { return }
        saved.hidden[key, default: []].append(rule)
    }

    func undoHidden() {
        guard let tab = current, let key = siteKey(tab.url), saved.hidden[key]?.isEmpty == false else { return }
        saved.hidden[key]?.removeLast()
        refreshHidden(key)
    }

    func showAllHidden() {
        guard let key = siteKey(current?.url) else { return }
        saved.hidden[key] = nil
        refreshHidden(key)
    }

    private func refreshHidden(_ key: String) {
        for t in tabs where siteKey(t.url) == key { t.applyHidden() }
    }

    // MARK: Blocking

    func isPaused(_ url: URL?) -> Bool { siteKey(url).map(saved.paused.contains) ?? false }

    func togglePause() {
        guard let key = siteKey(current?.url) else { return }
        if saved.paused.remove(key) == nil { saved.paused.insert(key) }
        current?.reload()
    }

    func activeLists(for url: URL?) -> [WKContentRuleList] {
        if isPaused(url) { return [] }
        return [("ads", saved.blockAds), ("trackers", saved.blockTrackers), ("cookies", saved.hideCookies)]
            .compactMap { $0.1 ? Blocker.shared.lists[$0.0] : nil }
    }

    // MARK: Pins

    /// Pins a tab: it leaves the list and lives in its tile. The tile stays when the tab closes.
    func pin(_ tab: Tab, at index: Int? = nil) {
        guard siteKey(tab.url) != nil else { return }
        let twin = pin(of: tab) == nil ? saved.pins.first { pageKey($0.url) == pageKey(tab.url) } : nil
        if let twin, openTab(for: twin) != nil {
            // Its tile already has a tab, so this one stays in the list with whatever is on it.
            if let index { place(twin, at: index) }
            return say("This page is already pinned")
        }
        let pin = pin(of: tab) ?? twin ?? Pin(url: tab.url, title: tab.title)
        tab.pinID = pin.id
        tab.groupID = nil
        place(pin, at: index)
    }

    /// Folds together duplicates saved by earlier versions. Spare tabs go back to the list.
    private func mergePins() {
        var kept: [String: Pin] = [:], pins: [Pin] = []
        for p in saved.pins {
            guard let key = pageKey(p.url), let first = kept[key] else {
                if let key = pageKey(p.url) { kept[key] = p }
                pins.append(p)
                continue
            }
            if openTab(for: first) == nil { openTab(for: p)?.pinID = first.id }
        }
        if pins.count != saved.pins.count { saved.pins = pins }
    }

    func unpin(_ pin: Pin) {
        saved.pins.removeAll { $0.id == pin.id }
        tidy()
    }

    private func place(_ pin: Pin, at index: Int?) {
        var pins = saved.pins.filter { $0.id != pin.id }
        pins.insert(pin, at: min(index ?? pins.count, pins.count))
        saved.pins = pins
        tidy()
    }

    func openPin(_ pin: Pin) {
        if let t = openTab(for: pin) { return select(t) }
        let t = Tab(url: pin.url, title: pin.title, browser: self)
        t.pinID = pin.id
        tabs.append(t)
        select(t)
    }

    func returnToPin() { if let p = pin(of: current) { current?.load(p.url) } }

    // MARK: Drag and drop

    enum Dragged: Equatable { case tab(UUID), pin(Pin) }

    /// AppKit does not report when a SwiftUI drag ends, so watch for the mouse button.
    func beginDrag(_ item: Dragged) {
        dragged = item
        Task {
            dragging = true
            while NSEvent.pressedMouseButtons & 1 == 1 { try? await Task.sleep(for: .milliseconds(80)) }
            try? await Task.sleep(for: .milliseconds(250))
            dragging = false
            dragged = nil
        }
    }

    /// The dragged item as a tab, taken out of the pinned tiles when it is going into the list.
    private func takeDragged(unpin remove: Bool) -> Tab? {
        defer { dragged = nil }
        switch dragged {
        case .tab(let id): return tab(id)
        case .pin(let p):
            let t = openTab(for: p) ?? {
                let t = Tab(url: p.url, title: p.title, browser: self)
                t.pinID = p.id
                tabs.append(t)
                return t
            }()
            if remove { unpin(p) }
            return t
        case nil: return nil
        }
    }

    private func move(_ tab: Tab, before target: Tab, after: Bool = false) {
        guard tab.id != target.id, let from = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let t = tabs.remove(at: from)
        let i = tabs.firstIndex { $0.id == target.id } ?? tabs.count
        tabs.insert(t, at: after ? min(i + 1, tabs.count) : i)
    }

    @discardableResult func dropOnPins(at index: Int? = nil) -> Bool {
        if case .pin(let p) = dragged { dragged = nil; place(p, at: index); return true }
        guard let t = takeDragged(unpin: false), siteKey(t.url) != nil else { return false }
        pin(t, at: index)
        return true
    }

    /// Drops before a tab, joining whatever group that tab is in.
    @discardableResult func dropOnTab(_ target: Tab) -> Bool {
        if case .tab(target.id) = dragged { dragged = nil; return false }
        guard let t = takeDragged(unpin: true) else { return false }
        if split(of: t.id) != split(of: target.id) { removeFromSplit(t.id) }
        t.groupID = target.groupID
        move(t, before: target)
        tidy()
        return true
    }

    /// Drops into a group, or at the end of the loose tabs when group is nil.
    @discardableResult func dropOnGroup(_ group: UUID?) -> Bool {
        guard let t = takeDragged(unpin: true) else { return false }
        removeFromSplit(t.id)
        t.groupID = group
        if let last = tabs.last { move(t, before: last, after: true) }
        tidy()
        return true
    }

    @discardableResult func dropOnPage(right: Bool) -> Bool {
        guard let c = current, let t = takeDragged(unpin: false) else { return false }
        return addToSplit(t, beside: c, right: right)
    }

    // MARK: History and notices

    func record(_ url: URL, _ title: String) {
        guard !isPrivate, ["http", "https"].contains(url.scheme) else { return }
        history.removeAll { $0.url == url }
        history.insert(Visit(url: url, title: title.isEmpty ? url.absoluteString : title, date: .now), at: 0)
        if history.count > 5000 { history.removeLast(history.count - 5000) }
        scheduleSave()
    }

    func forget(_ visit: Visit) { history.removeAll { $0.url == visit.url }; scheduleSave() }

    /// Clears visits since a date, or all of them.
    func clearHistory(since date: Date? = nil) {
        history.removeAll { date == nil || $0.date >= date! }
        scheduleSave()
    }

    func say(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { notice = nil } }
    }

    func clearData() async {
        history = []
        closed = []
        icons = [:]
        try? FileManager.default.removeItem(at: folder.appending(path: "icons"))
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        saveNow()
        say("Browsing data cleared")
    }

    // MARK: Site icons

    private func iconFile(_ site: String) -> URL { folder.appending(path: "icons").appending(path: site.replacingOccurrences(of: "/", with: "_")) }

    func icon(for url: URL) -> NSImage? { siteKey(url).flatMap { icons[$0] } }

    func storeIcon(_ data: Data, for site: String) {
        // Icons are drawn at 34 points at most, so keep a small copy and drop the original.
        guard data.count < 1_000_000, let full = NSImage(data: data), full.size.width > 0, full.size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 68, pixelsHigh: 68, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        let scale = 68 / max(full.size.width, full.size.height), w = full.size.width * scale, h = full.size.height * scale
        full.draw(in: NSRect(x: (68 - w) / 2, y: (68 - h) / 2, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]), let image = NSImage(data: data) else { return }
        icons[site] = image
        if isPrivate { return }
        try? FileManager.default.createDirectory(at: folder.appending(path: "icons"), withIntermediateDirectories: true)
        try? data.write(to: iconFile(site), options: .atomic)
    }

    private func loadIcons() {
        for site in Set((tabs.map(\.url) + saved.pins.map(\.url)).compactMap(siteKey)) {
            if let d = try? Data(contentsOf: iconFile(site)), let image = NSImage(data: d) { icons[site] = image }
        }
    }

    // MARK: Saving

    func scheduleSave() {
        if isPrivate { return }
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { saveNow() } }
    }

    func saveNow() {
        if isPrivate { return }
        var s = saved
        s.tabs = tabs.map(\.saved)
        s.current = tabs.firstIndex { $0.id == currentID } ?? 0
        try? JSONEncoder().encode(s).write(to: folder.appending(path: "state.json"), options: .atomic)
        try? JSONEncoder().encode(history).write(to: folder.appending(path: "history.json"), options: .atomic)
    }
}
