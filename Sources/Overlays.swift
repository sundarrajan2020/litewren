import SwiftUI
import WebKit
import UniformTypeIdentifiers

extension View {
    /// Puts the cursor in a field when it appears or is asked for again.
    func takesFocus(_ focused: FocusState<Bool>.Binding, _ browser: Browser) -> some View {
        modifier(TakesFocus(focused: focused, browser: browser))
    }
}

private struct TakesFocus: ViewModifier {
    let focused: FocusState<Bool>.Binding, browser: Browser
    @State private var attempt: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.onAppear(perform: grab).onChange(of: browser.focusRequest) { grab() }.onDisappear { attempt?.cancel() }
    }

    /// One request can be lost while the page it replaces is still letting go of the keyboard,
    /// so check that the cursor really arrived and ask again if not.
    private func grab() {
        attempt?.cancel()
        attempt = Task { @MainActor in
            for pause in [0, 30, 60, 120, 240] {
                try? await Task.sleep(for: .milliseconds(pause))
                if Task.isCancelled || (browser.window?.firstResponder as? NSTextView)?.isFieldEditor == true { return }
                if focused.wrappedValue {
                    focused.wrappedValue = false
                    await Task.yield()
                }
                focused.wrappedValue = true
            }
        }
    }
}

struct PickerDock: View {
    @EnvironmentObject var browser: Browser
    var body: some View {
        let n = browser.hiddenRules(browser.current?.url).count
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Hide Distracting Items").fontWeight(.semibold)
                Text(n == 0 ? "Click anything on the page to hide it" : "\(n) item\(n == 1 ? "" : "s") hidden on this site")
                    .font(.system(size: 11)).foregroundStyle(.secondary).contentTransition(.numericText())
            }.frame(minWidth: 210, alignment: .leading)
            IconButton(icon: "arrow.uturn.backward", help: "Undo") { browser.undoHidden() }.disabled(n == 0).opacity(n == 0 ? 0.35 : 1)
            Button("Undo All") { browser.showAllHidden() }.disabled(n == 0).help("Show everything hidden on this site")
            Button("Cancel") { browser.cancelPicking() }.help("Put back what you hid just now")
            Button("Done") { browser.endPicking() }.buttonStyle(.borderedProminent)
        }
        .buttonBorderShape(.capsule).controlSize(.large).lineLimit(1).fixedSize()
        .padding(.leading, 20).padding(.trailing, 10).frame(height: 56).floating(28)
        .animation(Motion.pop, value: n)
    }
}

/// The title row shared by the floating panels.
private struct PanelHeader<Actions: View>: View {
    @EnvironmentObject var browser: Browser
    let title: String
    @ViewBuilder let actions: Actions
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 17, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            actions
            Island { IconButton(icon: "xmark", help: "Close (Esc)") { browser.panel = nil } }
        }.padding(.leading, 22).padding(.trailing, 14).frame(height: 62)
    }
}

private struct EmptyNote: View {
    let icon: String, title: String, text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 36, weight: .light)).foregroundStyle(.tertiary).padding(.bottom, 4)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 40)
    }
}

private struct HistoryPanel: View {
    @EnvironmentObject var browser: Browser
    @State private var filter = ""
    @FocusState private var focused: Bool

    private struct Day: Identifiable { let id: Date, name: String; var visits: [Visit] }

    private var days: [Day] {
        let cal = Calendar.current
        var out: [Day] = []
        let hits = browser.history.lazy.filter { filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) || $0.url.absoluteString.localizedCaseInsensitiveContains(filter) }
        for v in hits.prefix(500) {
            let day = cal.startOfDay(for: v.date)
            if out.last?.id == day { out[out.count - 1].visits.append(v); continue }
            let name = cal.isDateInToday(day) ? "Today" : cal.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
            out.append(Day(id: day, name: name, visits: [v]))
        }
        return out
    }

    var body: some View {
        let days = days
        VStack(spacing: 0) {
            PanelHeader(title: "History") {
                Island {
                    Menu {
                        Button("Last Hour") { clear(.now.addingTimeInterval(-3600)) }
                        Button("Today") { clear(Calendar.current.startOfDay(for: .now)) }
                        Divider()
                        Button("All History", role: .destructive) { clear(nil) }
                    } label: { Text("Clear") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, 11).disabled(browser.history.isEmpty)
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search history", text: $filter).textFieldStyle(.plain).focused($focused)
                    .onSubmit { if let v = days.first?.visits.first { open(v) } }
                if !filter.isEmpty { Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).accessibilityLabel("Clear Search") }
            }
            .padding(.horizontal, 12).frame(height: 34).background(.primary.opacity(0.055), in: .capsule).padding(.horizontal, 18).padding(.bottom, 10)
            Divider()
            if days.isEmpty {
                if filter.isEmpty { EmptyNote(icon: "clock", title: browser.isPrivate ? "No History in Private Windows" : "No History Yet", text: browser.isPrivate ? "Pages you visit here are not recorded." : "Pages you visit will appear here.") }
                else { EmptyNote(icon: "magnifyingglass", title: "No Results", text: "Nothing in your history matches “\(filter)”.") }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(days) { d in
                            SideHeader(text: d.name).padding(.leading, 10).padding(.top, 14).padding(.bottom, 4)
                            ForEach(d.visits, id: \.url) { v in HistoryRow(visit: v) { open(v) } }
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 14)
                }.animation(Motion.glide, value: browser.history.count)
            }
        }
        .takesFocus($focused, browser)
    }
    private func open(_ v: Visit) { browser.panel = nil; browser.open(v.url) }
    private func clear(_ date: Date?) { withAnimation(Motion.glide) { browser.clearHistory(since: date) } }
}

private struct HistoryRow: View {
    @EnvironmentObject var browser: Browser
    let visit: Visit
    let action: () -> Void
    @State private var over = false
    var body: some View {
        HStack(spacing: 11) {
            SiteIcon(image: browser.icon(for: visit.url), url: visit.url, size: 18)
            Text(visit.title).lineLimit(1)
            Text(siteKey(visit.url) ?? "").foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
            Spacer(minLength: 8)
            ZStack(alignment: .trailing) {
                Text(visit.date.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary).monospacedDigit().opacity(over ? 0 : 1)
                Button { browser.forget(visit) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(.rect) }
                    .buttonStyle(PressStyle()).opacity(over ? 1 : 0).help("Remove from History").accessibilityLabel("Remove from History")
            }.font(.system(size: 12)).fixedSize()
        }
        .padding(.horizontal, 10).frame(height: 36).background(RowFill(selected: false, over: over).scaleEffect(over ? 1 : 0.99))
        .contentShape(.rect).onTapGesture(perform: action).onHover { over = $0 }.help(visit.url.absoluteString)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Open in New Tab", action: action)
            Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(visit.url.absoluteString, forType: .string) }
            Divider()
            Button("Remove from History") { browser.forget(visit) }
        }
    }
}

private struct DownloadsPanel: View {
    @ObservedObject var downloads: Downloads
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Downloads") {
                Island { IconButton(icon: "folder", help: "Open Downloads Folder") { NSWorkspace.shared.open(.downloadsDirectory) } }
                Island { Button("Clear") { withAnimation(Motion.glide) { downloads.clear() } }.buttonStyle(PressStyle()).padding(.horizontal, 11).disabled(!downloads.items.contains { $0.done || $0.failure != nil }).help("Clear the list. Files stay where they are") }
            }
            Divider()
            if downloads.items.isEmpty { EmptyNote(icon: "arrow.down.circle", title: "No Downloads Yet", text: "Files you download will appear here.") }
            else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(downloads.items) { DownloadRow(item: $0, downloads: downloads).transition(.haze(scale: 0.95)) } }.padding(12)
                }.animation(Motion.glide, value: downloads.items.count)
            }
        }
    }
}

private struct DownloadRow: View {
    @ObservedObject var item: DownloadItem
    let downloads: Downloads
    @State private var over = false

    private func size(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)) }
    private var busy: Bool { !item.done && item.failure == nil }
    private var exists: Bool { FileManager.default.fileExists(atPath: item.file.path) }
    private var detail: String {
        if let f = item.failure { return f }
        if item.done { return exists ? "\(size(item.total)) · \(item.date.formatted(date: .omitted, time: .shortened))" : "Moved or deleted" }
        return item.total > 0 ? "\(size(item.received)) of \(size(item.total))" : item.received > 0 ? size(item.received) : "Starting…"
    }

    var body: some View {
        HStack(spacing: 13) {
            Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: item.file.pathExtension) ?? .data)).resizable().frame(width: 36, height: 36)
                .opacity(item.failure != nil ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if busy {
                    GeometryReader { g in
                        Capsule().fill(.primary.opacity(0.09))
                        Capsule().fill(Color.accentColor).frame(width: max(g.size.width * min(max(item.progress, 0), 1), 4)).animation(Motion.glide, value: item.progress)
                    }.frame(height: 4)
                }
                Text(detail).font(.system(size: 11)).foregroundStyle(item.failure != nil ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).lineLimit(1).monospacedDigit()
            }
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                if busy { IconButton(icon: "xmark", help: "Cancel") { item.cancel() } }
                else {
                    if item.done, exists { IconButton(icon: "magnifyingglass", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.file]) } }
                    IconButton(icon: "xmark", help: "Remove from List") { downloads.remove(item) }.opacity(over ? 1 : 0)
                }
            }
        }
        .padding(.horizontal, 12).frame(height: 62).background(RowFill(selected: false, over: over))
        .contentShape(.rect).onHover { over = $0 }
        .onTapGesture(count: 2) { if item.done, exists { NSWorkspace.shared.open(item.file) } }
        .help(item.done ? "Double-click to open" : item.name)
        .contextMenu {
            if item.done, exists {
                Button("Open") { NSWorkspace.shared.open(item.file) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.file]) }
            }
            if busy { Button("Cancel") { item.cancel() } } else { Button("Remove from List") { downloads.remove(item) } }
        }
    }
}

struct PanelOverlay: View {
    @EnvironmentObject var browser: Browser
    @Environment(\.colorScheme) private var scheme
    let panel: Panel
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack {
            Color.black.opacity(scheme == .dark ? 0.3 : 0.1).contentShape(.rect).onTapGesture { browser.panel = nil }
            Group { switch panel { case .history: HistoryPanel(); case .downloads: DownloadsPanel(downloads: browser.downloads) } }
                .font(.system(size: 13)).frame(maxWidth: 580, maxHeight: 540)
                .background { ZStack { Surface(); Tint().opacity(0.45) }.clipShape(shape) }
                .clipShape(shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.09), lineWidth: 0.5).allowsHitTesting(false) }
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: 40, y: 18)
                .padding(30).transition(.haze(scale: 0.93, y: 14)).accessibilityAddTraits(.isModal)
        }
    }
}

/// Hold Control and tap Tab to move through recent tabs.
struct Switcher: View {
    @EnvironmentObject var browser: Browser
    @Namespace private var space
    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(browser.switcher.enumerated()), id: \.element) { i, id in
                if let t = browser.tab(id) {
                    VStack(spacing: 10) {
                        SiteIcon(image: t.icon ?? browser.icon(for: t.url), url: t.url, size: 34)
                        Text(t.title).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center).frame(height: 32, alignment: .top)
                    }
                    .padding(12).frame(width: 128, height: 112)
                    .background {
                        if i == browser.switcherIndex { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(0.2)).matchedGeometryEffect(id: "choice", in: space) }
                    }
                }
            }
        }
        .padding(10).floating(22).animation(Motion.quick, value: browser.switcherIndex)
    }
}

struct FindBar: View {
    @EnvironmentObject var browser: Browser
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 4) {
            TextField("Find on page", text: $browser.findText).textFieldStyle(.plain).focused($focused).frame(width: 190)
                .onSubmit { Task { await browser.find() }; focused = true }
                .onExitCommand { browser.closeFind() }
            if browser.findMissing { Text("No matches").font(.caption).foregroundStyle(.secondary) }
            IconButton(icon: "chevron.up", help: "Previous") { Task { await browser.find(backwards: true) } }
            IconButton(icon: "chevron.down", help: "Next") { Task { await browser.find() } }
            IconButton(icon: "xmark", help: "Close") { browser.closeFind() }
        }
        .padding(.leading, 14).padding(.trailing, 5).frame(height: 40)
        .floating(20)
        .takesFocus($focused, browser)
    }
}

// MARK: - Command bar

private struct Suggestion: Identifiable {
    let id: String, icon: String, title: String, note: String
    let run: () -> Void
}

struct CommandOverlay: View {
    @EnvironmentObject var browser: Browser
    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.12).contentShape(.rect).onTapGesture { browser.commandOpen = false }
            CommandPanel(inline: false).frame(width: 620).transition(.haze(scale: 0.94, y: -14)).padding(.top, 110)
        }
    }
}

/// The search box with its suggestions: floating over a page, or sitting on the new tab page.
struct CommandPanel: View {
    let inline: Bool
    @EnvironmentObject var browser: Browser
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool
    @State private var index = 0
    @Namespace private var space

    private var items: [Suggestion] {
        let q = browser.commandText.trimmingCharacters(in: .whitespaces)
        var out: [Suggestion] = []
        if inline, q.isEmpty { return out }
        let editing = browser.mode == .current && q == browser.current?.url.absoluteString
        if browser.mode == .tabs {
            return browser.ordered.filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || $0.url.absoluteString.localizedCaseInsensitiveContains(q) }.prefix(9).map { t in
                .init(id: "t\(t.id)", icon: t.pinID == nil ? "square.on.square" : "pin", title: t.title, note: siteKey(t.url) ?? "") { browser.choose(t) }
            }
        }
        // Return on an untouched address stays on this page, rather than jumping to the first open tab below.
        if editing, let tab = browser.current {
            out.append(.init(id: "go", icon: "arrow.clockwise", title: tab.title, note: "Reload") { browser.commandOpen = false; tab.reload() })
        }
        if !q.isEmpty, !editing {
            let url = address(from: q)
            out.append(.init(id: "go", icon: url == nil ? "magnifyingglass" : "globe", title: q, note: url == nil ? "Search \(browser.saved.engine.rawValue)" : "Open") { browser.submit(q) })
        }
        func hit(_ t: String, _ u: URL) -> Bool { t.localizedCaseInsensitiveContains(q) || u.absoluteString.localizedCaseInsensitiveContains(q) }
        for t in browser.ordered.filter({ $0.id != browser.currentID && (q.isEmpty || editing || hit($0.title, $0.url)) }).prefix(4) {
            out.append(.init(id: "t\(t.id)", icon: "square.on.square", title: t.title, note: browser.mode == .split ? "Add to split" : "Switch to tab") { browser.choose(t) })
        }
        if !editing {
            for v in browser.history.lazy.filter({ q.isEmpty || hit($0.title, $0.url) }).prefix(4) {
                out.append(.init(id: "h\(v.url)", icon: "clock", title: v.title, note: siteKey(v.url) ?? "") { browser.go(v.url) })
            }
        }
        if browser.current != nil, browser.mode == .current {
            let paused = browser.isPaused(browser.current?.url)
            let actions: [Suggestion] = [
                .init(id: "a1", icon: "eye.slash", title: "Hide distracting items", note: "⇧⌘H") { browser.startPicking() },
                .init(id: "a2", icon: "shield", title: paused ? "Resume ad blocking on this site" : "Pause ad blocking on this site", note: "Action") { browser.commandOpen = false; browser.togglePause() },
            ]
            out += actions.filter { q.isEmpty || editing || $0.title.localizedCaseInsensitiveContains(q) }
        }
        return out
    }

    var body: some View {
        let items = items
        VStack(spacing: 2) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(browser.mode == .tabs ? "Search tabs" : browser.mode == .split ? "Open beside this page" : "Search or enter address", text: $browser.commandText).textFieldStyle(.plain).focused($focused)
                    .onSubmit { if items.indices.contains(index) { items[index].run() } else { browser.submit(browser.commandText) } }
                    .onKeyPress(keys: [.return]) { k in
                        guard k.modifiers.contains([.command, .shift]) else { return .ignored }
                        browser.submit(browser.commandText, search: true)
                        return .handled
                    }
                    .onKeyPress(.downArrow) { index = min(index + 1, max(items.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { index = max(index - 1, 0); return .handled }
                    .onKeyPress(.escape) { if inline { browser.commandText = "" } else { browser.commandOpen = false }; return .handled }
            }
            .font(.system(size: 16)).padding(.horizontal, 14).frame(height: 44)
            ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                Button(action: s.run) {
                    HStack(spacing: 13) {
                        Image(systemName: s.icon).frame(width: 18).foregroundStyle(.secondary)
                        Text(s.title).lineLimit(1)
                        Spacer()
                        Text(s.note).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.horizontal, 14).frame(height: 40)
                    .background { if i == index { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.14)).matchedGeometryEffect(id: "choice", in: space) } }
                    .contentShape(.rect)
                }.buttonStyle(.plain).transition(.opacity).onHover { if $0 { index = i } }
            }
        }
        .font(.system(size: 14)).padding(8)
        .background(scheme == .dark ? Color(red: 0.19, green: 0.195, blue: 0.23) : .white, in: .rect(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(inline ? 0.12 : 0.28), radius: inline ? 14 : 34, y: inline ? 4 : 14)
        .animation(Motion.quick, value: index).animation(Motion.glide, value: items.map(\.id))
        .takesFocus($focused, browser)
        .onChange(of: browser.commandText) { index = 0 }
    }
}
