import SwiftUI
import WebKit
import UniformTypeIdentifiers

extension UTType { static let litewrenItem = UTType(exportedAs: "app.litewren.tab") }

/// The payload stays inside the app, so a web page can never read a dropped tab.
func dragItem() -> NSItemProvider {
    let p = NSItemProvider()
    p.registerDataRepresentation(forTypeIdentifier: UTType.litewrenItem.identifier, visibility: .ownProcess) { done in
        DispatchQueue.main.async { done(Data([1]), nil) }
        return nil
    }
    return p
}

/// What follows the pointer during a drag: just the icon, the size of the tile it may become.
private struct DragChip: View {
    let image: NSImage?, url: URL
    var body: some View {
        SiteIcon(image: image, url: url, size: 17).frame(width: 46, height: 41)
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
    }
}

struct SiteIcon: View {
    let image: NSImage?, url: URL, size: CGFloat
    var body: some View {
        if let image { Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size).clipShape(.rect(cornerRadius: 4)) }
        else {
            let name = siteKey(url) ?? "?"
            let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % 360) / 360
            RoundedRectangle(cornerRadius: 5).fill(Color(hue: hue, saturation: 0.5, brightness: 0.72)).frame(width: size, height: size)
                .overlay { Text(name.prefix(1).uppercased()).font(.system(size: size * 0.62, weight: .bold)).foregroundStyle(.white) }
        }
    }
}

/// The sidebar as a floating, rounded sheet inset from the window's edges.
struct SidebarPanel: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Sidebar()
            .background { ZStack { Vibrancy(); Tint().opacity(0.86) }.clipShape(shape) }
            .overlay { shape.strokeBorder(.white.opacity(scheme == .dark ? 0.12 : 0.9), lineWidth: 1).allowsHitTesting(false) }
            .clipShape(shape)
            .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.13), radius: 13, y: 3)
            .padding(8)
    }
}

/// A quiet heading above a run of rows.
struct SideHeader: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
}

let folderColors: [(name: String, color: Color)] = [("Blue Folder", Color(red: 0.4, green: 0.69, blue: 0.88)), ("Red", .red), ("Orange", .orange), ("Yellow", .yellow), ("Green", .green), ("Purple", .purple), ("Grey", .gray)]

struct RowFill: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let selected: Bool, over: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(selected ? (scheme == .dark ? 0.11 : 0.065) : over ? 0.035 : 0))
            .overlay { if selected, contrast == .increased { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary, lineWidth: 1) } }
            .animation(Motion.quick, value: over)
    }
}

struct Sidebar: View {
    @EnvironmentObject var browser: Browser
    @Namespace private var space
    @State private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Spacer()
                IconButton(icon: "sidebar.left", help: browser.saved.sidebar && !browser.focusMode ? "Hide Sidebar" : "Keep Sidebar Open") {
                    if browser.focusMode { browser.focusMode = false; browser.saved.sidebar = true } else { browser.saved.sidebar.toggle() }
                }
            }.padding(.leading, 74).frame(height: 38).padding(.bottom, 6)
            if !browser.saved.pins.isEmpty { SideHeader(text: "Favourites").padding(.leading, 9).padding(.bottom, 2).transition(.opacity) }
            PinGrid()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(browser.saved.groups) { GroupSection(group: $0) }
                        HStack {
                            SideHeader(text: browser.isPrivate ? "Private" : "Recents")
                            Spacer()
                            if over { Button("Clear") { browser.closeUnpinned() }.buttonStyle(.plain).font(.system(size: 12)).help("Close All Unpinned Tabs") }
                        }
                        .foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: 28).contentShape(.rect)
                        TabList(group: nil)
                        if browser.current == nil {
                            HStack(spacing: 8) { Image(systemName: "plus.circle").frame(width: 16); Text("New Tab"); Spacer() }
                                .foregroundStyle(Color.accentColor).padding(.horizontal, 9).frame(height: 34).background(RowFill(selected: true, over: false).matched("selection"))
                                .transition(.haze(scale: 0.94))
                        }
                        Button { NSEvent.modifierFlags.contains(.option) ? browser.showCommand(.split) : browser.newTab() } label: {
                            HStack(spacing: 8) { Image(systemName: "plus").frame(width: 16); Text("New Tab"); Spacer() }
                                .padding(.horizontal, 9).frame(height: 34).contentShape(.rect)
                        }.buttonStyle(.plain).foregroundStyle(.secondary).help("New Tab. Option-click to open beside this one")
                        Color.clear.frame(height: 60).contentShape(.rect)
                            .onDrop(of: [.litewrenItem], isTargeted: nil) { _ in withAnimation(Motion.glide) { browser.dropOnGroup(nil) } }
                    }.padding(.horizontal, 2)
                }
                .scrollIndicators(.never)
                .onChange(of: browser.currentID) { _, id in if let id { withAnimation(Motion.glide) { scroll.scrollTo(id) } } }
            }
            HStack {
                DownloadsButton(downloads: browser.downloads)
                Spacer()
                IconButton(icon: "clock", help: "History") { browser.panel = .history }
            }.padding(.vertical, 8).foregroundStyle(.secondary)
        }
        .font(.system(size: 13)).padding(.horizontal, 8).onHover { over = $0 }
        .environment(\.motionSpace, space).animation(Motion.glide, value: browser.arrangement)
    }
}

private struct DownloadsButton: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var downloads: Downloads
    var body: some View {
        let busy = downloads.items.contains { !$0.done && $0.failure == nil }
        IconButton(icon: busy ? "arrow.down.circle.fill" : "arrow.down.to.line", help: "Downloads", active: busy) { browser.panel = .downloads }
    }
}

private struct GroupSection: View {
    @EnvironmentObject var browser: Browser
    let group: TabGroup
    @State private var over = false
    @State private var target = false
    @State private var name = ""
    @FocusState private var editing: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill").frame(width: 16).foregroundStyle(folderColors[(group.color ?? 0) % folderColors.count].color.gradient)
            if browser.renaming == group.id {
                TextField("Group name", text: $name).textFieldStyle(.plain).focused($editing)
                    .onSubmit { browser.rename(group.id, name) }
                    .onExitCommand { browser.renaming = nil }
                    .onChange(of: editing) { if !editing, browser.renaming == group.id { browser.rename(group.id, name) } }
                    .onAppear { name = group.name; DispatchQueue.main.async { editing = true } }
            } else {
                Text(group.name).fontWeight(.medium).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if over { Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).rotationEffect(.degrees(group.collapsed ? 0 : 90)).foregroundStyle(.secondary) }
            }
        }
        .padding(.horizontal, 9).frame(height: 34).background(RowFill(selected: false, over: over))
        .overlay { if target { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
        .contentShape(.rect)
        .onTapGesture { withAnimation(Motion.glide) { browser.toggle(group) } }
        .onHover { over = $0 }
        .onDrop(of: [.litewrenItem], isTargeted: $target) { _ in withAnimation(Motion.glide) { browser.dropOnGroup(group.id) } }
        .accessibilityLabel("\(group.name), tab group").accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Rename…") { browser.renaming = group.id }
            Picker("Colour", selection: Binding(get: { group.color ?? 0 }, set: { browser.setColor($0, of: group) })) {
                ForEach(folderColors.indices, id: \.self) { Text(folderColors[$0].name).tag($0) }
            }
            Button("Ungroup") { browser.ungroup(group) }
            Divider()
            Button("Close Group") { browser.closeGroup(group) }
        }
        // A collapsed group still shows the tab you are on.
        TabList(group: group.id, onlyCurrent: group.collapsed).padding(.leading, 12)
    }
}

/// Tabs of one group. Members of a split share a single row.
private struct TabList: View {
    @EnvironmentObject var browser: Browser
    let group: UUID?
    var onlyCurrent = false
    var body: some View {
        let tabs = browser.tabs(in: group)
        VStack(spacing: 2) {
            ForEach(tabs) { tab in
                let row = browser.split(of: tab.id)?.tabs.compactMap { id in tabs.first { $0.id == id } } ?? [tab]
                if row.first?.id == tab.id, !onlyCurrent || row.contains(where: { $0.id == browser.currentID }) {
                    if row.count == 1 { TabRow(tab: tab).id(tab.id)
                        // Leaves quickly, so its title is gone before the rows below slide over it.
                        .transition(.asymmetric(insertion: .haze(scale: 0.92), removal: .opacity.animation(.easeOut(duration: 0.1)))) } else {
                        HStack(spacing: 2) { ForEach(row) { TabRow(tab: $0, compact: true).id($0.id) } }
                            .padding(2).background(.primary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }
}

private struct TabRow: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var tab: Tab
    var compact = false
    @State private var over = false
    @State private var target = false
    var body: some View {
        let on = browser.currentID == tab.id
        // A row whose tab is pinned is on its way out, so it stays dim instead of flashing back.
        let lifted = tab.pinID != nil || browser.dragging && browser.dragged == .tab(tab.id)
        // A dropped tab is already under the pointer, so a drag must not also fly these shapes from row to tile.
        let role = browser.dragging ? "row-" : ""
        HStack(spacing: 8) {
            SiteIcon(image: tab.icon ?? browser.icon(for: tab.url), url: tab.url, size: 16).matched("\(role)icon\(tab.id)")
            Text(tab.title).lineLimit(1).foregroundStyle(on ? Color.accentColor : .primary).frame(maxWidth: .infinity, alignment: .leading)
            if over && !compact {
                Button { browser.close(tab) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 20, height: 20).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Close Tab").accessibilityLabel("Close Tab")
            } else if tab.web == nil, !on, !compact {
                Image(systemName: "moon.zzz").font(.system(size: 10)).foregroundStyle(.secondary).help("Sleeping")
            }
        }
        .padding(.leading, 9).padding(.trailing, 7).frame(height: compact ? 32 : 34)
        .background { if on { RowFill(selected: true, over: false).matched("\(role)selection") } else { RowFill(selected: false, over: over) } }
        .overlay { if browser.selection.contains(tab.id) { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1.5) } }
        .overlay(alignment: .top) { if target { Capsule().fill(Color.accentColor).frame(height: 3).offset(y: -2) } }
        .opacity(lifted ? 0.35 : tab.web == nil && !on ? 0.6 : 1).animation(Motion.quick, value: lifted)
        .contentShape(.rect)
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) {
                if browser.selection.isEmpty, let c = browser.current, c.pinID == nil { browser.selection = [c.id] }
                if browser.selection.remove(tab.id) == nil { browser.selection.insert(tab.id) }
            } else { browser.select(tab) }
        }
        .onDrag { browser.beginDrag(.tab(tab.id)); return dragItem() } preview: { DragChip(image: tab.icon ?? browser.icon(for: tab.url), url: tab.url) }
        .onDrop(of: [.litewrenItem], isTargeted: $target) { _ in withAnimation(Motion.glide) { browser.dropOnTab(tab) } }
        .onHover { over = $0 }.help(tab.title)
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .contextMenu { TabMenu(tab: tab) }
    }
}

struct TabMenu: View {
    @EnvironmentObject var browser: Browser
    let tab: Tab
    var body: some View {
        if let p = browser.pin(of: tab) { Button("Unpin Tab") { browser.unpin(p) } } else { Button("Pin Tab") { browser.pin(tab) } }
        if browser.split(of: tab.id) != nil { Button("Remove from Split") { withAnimation(Motion.glide) { browser.leaveSplit(tab.id) } } }
        else if let c = browser.current, c.id != tab.id { Button("Open Beside Current Tab") { browser.addToSplit(tab, beside: c) } }
        if tab.pinID == nil {
            Button(browser.selection.count > 1 ? "Group \(browser.selection.count) Tabs" : "New Group") {
                if browser.selection.isEmpty { browser.selection = [tab.id] }
                browser.newGroup()
            }
        }
        Divider()
        Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tab.url.absoluteString, forType: .string); browser.say("Link copied") }
        Button("Sleep Tab") { tab.sleep() }.disabled(tab.web == nil || browser.visible.contains { $0.id == tab.id })
        Divider()
        Button("Close Tab") { browser.close(tab) }
    }
}

private struct PinGrid: View {
    @EnvironmentObject var browser: Browser
    /// Where the dragged item would land. The tiles make room for it.
    @State private var slot: Int?
    @State private var width = 0.0
    private let gap = 6.0, height = 41.0, top = 4.0

    /// A tile, or the open space for a tab that is not pinned yet.
    private struct Cell: Identifiable { let id: UUID, pin: Pin? }
    private static let space = UUID()

    private var cells: [Cell] {
        var out = browser.saved.pins.map { Cell(id: $0.id, pin: $0) }
        guard let slot, let dragged = browser.dragged else { return out }
        var moving = Cell(id: Self.space, pin: nil)
        if case .pin(let p) = dragged { out.removeAll { $0.id == p.id }; moving = Cell(id: p.id, pin: p) }
        out.insert(moving, at: min(slot, out.count))
        return out
    }

    var body: some View {
        let cells = cells
        let columns = max(3, Int(browser.saved.sidebarWidth / 70))
        // A stack, so the hint and the first tile cross-fade in one place.
        ZStack(alignment: .top) {
            if cells.isEmpty {
                Label("Drag a tab here to pin", systemImage: "pin").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity).frame(height: height)
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                    .transition(.opacity.animation(.easeOut(duration: 0.12)))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap) {
                    ForEach(cells) { cell in
                        if let pin = cell.pin { PinTile(pin: pin, height: height) } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.16))
                                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5) }
                                .frame(height: height).transition(.opacity)
                        }
                    }
                }.transition(.opacity)
            }
        }
        .padding(.top, top).padding(.bottom, 8).contentShape(.rect)
        .background { GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = g.size.width } } }
        .onDrop(of: [.litewrenItem], delegate: PinDrop(browser: browser, slot: $slot) { point in
            let column = min(max(Int(point.x / ((width + gap) / Double(columns))), 0), columns - 1)
            return max(Int((point.y - top) / (height + gap)), 0) * columns + column
        })
        .onChange(of: browser.dragging) { if !browser.dragging, slot != nil { withAnimation(Motion.glide) { slot = nil } } }
    }
}

/// Tracks the cell under the pointer. Asking the whole grid keeps the answer steady while tiles move.
private struct PinDrop: DropDelegate {
    let browser: Browser
    @Binding var slot: Int?
    let index: (CGPoint) -> Int

    private func aim(_ info: DropInfo) {
        var last = browser.saved.pins.count
        if case .pin = browser.dragged { last -= 1 }
        let i = min(index(info.location), max(last, 0))
        if i != slot { withAnimation(Motion.quick) { slot = i } }
    }
    func validateDrop(info: DropInfo) -> Bool {
        switch browser.dragged {
        case .tab(let id): return browser.tab(id).flatMap { siteKey($0.url) } != nil
        case .pin: return true
        case nil: return false
        }
    }
    func dropEntered(info: DropInfo) { aim(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? { aim(info); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { withAnimation(Motion.quick) { slot = nil } }
    func performDrop(info: DropInfo) -> Bool {
        aim(info)
        return withAnimation(Motion.glide) {
            defer { slot = nil }
            return browser.dropOnPins(at: slot)
        }
    }
}

/// The icon of whatever page a tab is on right now.
private struct LiveIcon: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var tab: Tab
    let size: CGFloat
    var body: some View {
        SiteIcon(image: tab.icon ?? browser.icon(for: tab.url), url: tab.url, size: size)
            .id(siteKey(tab.url)).transition(.haze(scale: 0.6)).animation(Motion.pop, value: siteKey(tab.url))
    }
}

private struct PinTile: View {
    @EnvironmentObject var browser: Browser
    let pin: Pin, height: Double
    @State private var hover = false
    var body: some View {
        let tab = browser.openTab(for: pin)
        let on = tab != nil && tab?.id == browser.currentID
        let lifted = browser.dragging && browser.dragged == .pin(pin)
        // A tap gesture rather than a Button, because buttons swallow drags on macOS.
        Group { if let tab { LiveIcon(tab: tab, size: 17) } else { SiteIcon(image: browser.icon(for: pin.url), url: pin.url, size: 17) } }.matched("icon\(tab?.id ?? pin.id)")
            .frame(maxWidth: .infinity).frame(height: height)
            .background(.primary.opacity(hover ? 0.08 : 0.045), in: .rect(cornerRadius: 10, style: .continuous))
            .background { if on { RowFill(selected: true, over: false).matched("selection") } }
            .animation(Motion.quick, value: hover)
            .opacity(lifted ? 0.35 : 1).animation(Motion.quick, value: lifted)
            .transition(.haze(scale: 0.7))
            .contentShape(.rect).onTapGesture { browser.openPin(pin) }.onHover { hover = $0 }
            .onDrag { browser.beginDrag(.pin(pin)); return dragItem() } preview: { DragChip(image: tab?.icon ?? browser.icon(for: tab?.url ?? pin.url), url: tab?.url ?? pin.url) }
            .help(tab?.title ?? pin.title).accessibilityLabel(tab?.title ?? pin.title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .contextMenu {
                if let tab { TabMenu(tab: tab) } else { Button("Unpin") { browser.unpin(pin) } }
            }
    }
}

/// A pinned tile in the top bar, which takes drops itself.
private struct TopPin: View {
    @EnvironmentObject var browser: Browser
    let pin: Pin, index: Int
    @State private var over = false
    var body: some View {
        PinTile(pin: pin, height: 30).frame(width: 36)
            .overlay { if over { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
            .scaleEffect(over ? 1.06 : 1).animation(Motion.pop, value: over)
            .onDrop(of: [.litewrenItem], isTargeted: $over) { _ in withAnimation(Motion.glide) { browser.dropOnPins(at: index) } }
    }
}

/// Tabs across the top instead of the sidebar.
struct TopTabs: View {
    @EnvironmentObject var browser: Browser
    @Namespace private var space
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(browser.saved.pins.enumerated()), id: \.element.id) { i, p in TopPin(pin: p, index: i) }
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(browser.saved.groups) { g in
                            Button { withAnimation(Motion.glide) { browser.toggle(g) } } label: {
                                Label(g.name, systemImage: g.collapsed ? "folder" : "folder.fill").lineLimit(1).padding(.horizontal, 10).frame(height: 30)
                                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 9))
                            }.buttonStyle(.plain)
                            if !g.collapsed { ForEach(browser.tabs(in: g.id)) { TabRow(tab: $0, compact: true).frame(width: 150).id($0.id) } }
                        }
                        ForEach(browser.tabs(in: nil)) { TabRow(tab: $0, compact: true).frame(width: 150).id($0.id) }
                        IconButton(icon: "plus", help: "New Tab") { browser.newTab() }
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: browser.currentID) { _, id in if let id { withAnimation(Motion.glide) { scroll.scrollTo(id) } } }
            }
            IconButton(icon: "sidebar.left", help: "Show Tabs in Sidebar") { browser.saved.topTabs = false }
        }
        .font(.system(size: 13)).padding(.leading, 100).padding(.trailing, 10).frame(height: 54).background(Tint())
        .environment(\.motionSpace, space).animation(Motion.glide, value: browser.arrangement)
    }
}
