import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// The sidebar's pale wash of sky, fading to neutral.
struct Tint: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(stops: scheme == .dark
            ? [.init(color: Color(red: 0.135, green: 0.205, blue: 0.235), location: 0), .init(color: Color(red: 0.15, green: 0.165, blue: 0.175), location: 0.45), .init(color: Color(red: 0.16, green: 0.16, blue: 0.165), location: 1)]
            : [.init(color: Color(red: 0.905, green: 0.968, blue: 0.985), location: 0), .init(color: Color(red: 0.965, green: 0.982, blue: 0.98), location: 0.42), .init(color: Color(red: 0.98, green: 0.98, blue: 0.978), location: 1)],
            startPoint: UnitPoint(x: 0.6, y: 0), endPoint: UnitPoint(x: 0.4, y: 1))
    }
}

/// The plain surface behind pages and floating controls.
struct Surface: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { scheme == .dark ? Color(red: 0.11, green: 0.114, blue: 0.118) : Color.white }
}

/// A group of toolbar buttons floating above the page.
struct Island<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 3).frame(height: 36)
            .background(scheme == .dark ? Color(red: 0.19, green: 0.197, blue: 0.205) : .white, in: .capsule)
            .overlay { Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : scheme == .dark ? 0.12 : 0.05), lineWidth: contrast == .increased ? 1 : 0.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.1), radius: 11, y: 4)
    }
}

struct IslandDivider: View {
    var body: some View { Rectangle().fill(.primary.opacity(0.1)).frame(width: 1, height: 18) }
}

/// The window's own translucent material, which macOS makes solid when Reduce Transparency is on.
struct Vibrancy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

extension View {
    /// Shared look of everything that floats: material, a hairline edge and a soft shadow.
    func floating(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.09), lineWidth: 0.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.18), radius: 22, y: 9)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.88 : 1).opacity(c.isPressed ? 0.7 : 1)
            .animation(c.isPressed ? Motion.quick : Motion.pop, value: c.isPressed)
    }
}

struct IconButton: View {
    let icon: String, help: String
    var active = false
    var action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.75)))
                .frame(width: 34, height: 28)
                .background(.primary.opacity(active ? 0.1 : over && enabled ? 0.06 : 0), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(PressStyle()).onHover { over = $0 }.help(help).accessibilityLabel(help)
        .animation(Motion.quick, value: over)
    }
}

/// Hosts a tab's web view, clipped to the panel's corners.
private struct PageView: NSViewRepresentable {
    let web: WKWebView, tab: Tab, browser: Browser
    let corners: CACornerMask, active: Bool
    func makeNSView(context: Context) -> PageContainer {
        let v = PageContainer()
        v.browser = browser
        tab.host = v
        tab.hosts.add(v)
        v.wantsLayer = true
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }
    func updateNSView(_ v: PageContainer, context: Context) {
        v.layer?.cornerRadius = corners.isEmpty ? 0 : 12
        v.layer?.maskedCorners = corners
        // While layouts cross over, the outgoing one is still being updated. Only the newest
        // container may hold the page, or it would leave with the old layout.
        if tab.host == nil { tab.host = v }
        guard tab.host === v, web.superview !== v else { return }
        v.hold(web)
        if active, !(v.window?.firstResponder is NSText) { v.window?.makeFirstResponder(web) }
    }
    func makeCoordinator() -> Owner { Owner(tab: tab) }
    final class Owner { weak var tab: Tab?; init(tab: Tab) { self.tab = tab } }
    static func dismantleNSView(_ v: PageContainer, coordinator c: Owner) {
        guard let tab = c.tab else { return }
        tab.hosts.remove(v)
        guard tab.host === v else { return }
        tab.host = nil
        // The newest layout went first, so hand the page to the one that stayed.
        DispatchQueue.main.async {
            guard tab.host == nil, let web = tab.web, let stay = tab.hosts.allObjects.first(where: { $0.window != nil }) else { return }
            tab.host = stay
            stay.hold(web)
        }
    }
}

/// Window buttons are hidden while nothing sits beneath them.
private struct WindowButtons: NSViewRepresentable {
    let hidden: Bool, browser: Browser
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        let hidden = hidden, browser = browser
        DispatchQueue.main.async {
            browser.window = v.window
            if browser.isPrivate { v.window?.isRestorable = false }
            guard let window = v.window else { return }
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = hidden }
            place(in: window)
            context.coordinator.watch(window) { place(in: $0) }
        }
    }

    /// Centres the buttons in the taller toolbar. AppKit resets them on resize, so this runs again then.
    private func place(in window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen), let close = window.standardWindowButton(.closeButton), let bar = close.superview?.superview else { return }
        let height = 54.0
        let frame = NSRect(x: bar.frame.minX, y: window.frame.height - height, width: bar.frame.width, height: height)
        if bar.frame != frame { bar.frame = frame }
        for (i, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = window.standardWindowButton(kind) else { continue }
            b.setFrameOrigin(NSPoint(x: 21 + Double(i) * 23, y: (height - b.frame.height) / 2))
        }
    }

    func makeCoordinator() -> Watcher { Watcher() }
    final class Watcher {
        private var tokens: [NSObjectProtocol] = []
        func watch(_ window: NSWindow, _ action: @escaping @MainActor (NSWindow) -> Void) {
            guard tokens.isEmpty else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                    MainActor.assumeIsolated { if let window { action(window) } }
                })
            }
        }
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}

struct ContentView: View {
    @EnvironmentObject var browser: Browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var peeking = false
    @State private var startWidth: Double?

    var body: some View {
        let top = browser.saved.topTabs && !browser.focusMode
        let sidebar = browser.saved.sidebar && !browser.saved.topTabs && !browser.focusMode
        VStack(spacing: 0) {
            if top { TopTabs().transition(.move(edge: .top).combined(with: .opacity)) }
            HStack(spacing: 0) {
                if sidebar {
                    SidebarPanel().frame(width: browser.saved.sidebarWidth).overlay(alignment: .trailing) { resizer }.zIndex(2)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                VStack(spacing: 0) {
                    if !browser.focusMode { Toolbar(inset: !sidebar && !top).zIndex(1).transition(.move(edge: .top).combined(with: .opacity)) }
                    PageArea(sidebar: sidebar)
                }
            }
        }
        .background(Surface())
        .overlay(alignment: .leading) { if !sidebar && !top { peek } }
        .overlay { if browser.commandOpen { CommandOverlay().transition(.opacity) } }
        .overlay { if let p = browser.panel { PanelOverlay(panel: p).transition(.opacity) } }
        .overlay { if !browser.switcher.isEmpty { Switcher().transition(.haze(scale: 0.92)) } }
        .overlay(alignment: .bottomTrailing) {
            if let n = browser.notice {
                Text(n).lineLimit(1).padding(.horizontal, 16).frame(height: 38)
                    .floating(19).padding(24)
                    .transition(.haze(scale: 0.9, y: 24)).id(n)
            }
        }
        .background(WindowButtons(hidden: browser.focusMode && !peeking, browser: browser))
        .ignoresSafeArea()
        .animation(Motion.glide, value: sidebar)
        .animation(Motion.glide, value: top)
        .animation(Motion.glide, value: browser.focusMode)
        .animation(Motion.glide, value: peeking)
        .animation(Motion.pop, value: browser.notice)
        .animation(Motion.quick, value: browser.commandOpen)
        .animation(Motion.glide, value: browser.panel)
        .animation(Motion.quick, value: browser.switcher.isEmpty)
        .animation(Motion.pop, value: browser.picking)
        .animation(Motion.pop, value: browser.finding)
        .transaction { if reduceMotion { $0.animation = nil } }
        .frame(minWidth: 720, minHeight: 460)
        .focusedSceneObject(browser)
        .task { await browser.start() }
    }

    /// Touch the left edge to slide a hidden sidebar over the page.
    @ViewBuilder private var peek: some View {
        if peeking {
            SidebarPanel().frame(width: browser.saved.sidebarWidth).contentShape(.rect)
                .onHover { if !$0, !browser.dragging { peeking = false } }
                .transition(.move(edge: .leading))
        } else {
            Color.clear.frame(width: 6).contentShape(.rect).onHover { if $0 { peeking = true } }
        }
    }

    private var resizer: some View {
        Color.clear.frame(width: 7).contentShape(.rect).offset(x: 3)
            .onHover { ($0 ? NSCursor.resizeLeftRight : .arrow).set() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let start = startWidth ?? browser.saved.sidebarWidth
                    startWidth = start
                    browser.saved.sidebarWidth = min(max(start + g.translation.width, 200), 400)
                }
                .onEnded { _ in startWidth = nil })
    }
}

/// The page, or the panes of a split.
private struct PageArea: View {
    @EnvironmentObject var browser: Browser
    let sidebar: Bool
    var body: some View {
        let split = browser.split(of: browser.currentID)
        ZStack(alignment: .bottom) {
            if let split { SplitView(split: split) }
            else if let tab = browser.current { TabPage(tab: tab, corners: []).id(tab.id) }
            else { StartPage() }
            if browser.dragging, browser.current != nil {
                HStack(spacing: 0) { DropHalf(right: false); DropHalf(right: true) }
            }
            if browser.picking { PickerDock().padding(.bottom, 24).transition(.haze(scale: 0.88, y: 50)) }
        }
        .overlay(alignment: .topTrailing) { if browser.finding { FindBar().padding(12).transition(.haze(scale: 0.92, y: -30)) } }
    }
}

private struct DropHalf: View {
    @EnvironmentObject var browser: Browser
    let right: Bool
    @State private var over = false
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(over ? 0.22 : 0.001))
            .overlay {
                if over { Label(right ? "Open on the right" : "Open on the left", systemImage: right ? "rectangle.righthalf.filled" : "rectangle.lefthalf.filled")
                    .fontWeight(.semibold).padding(.horizontal, 16).frame(height: 38).background(.regularMaterial, in: .capsule).transition(.haze(scale: 0.85)) }
            }
            .padding(6).scaleEffect(over ? 1 : 0.97).animation(Motion.pop, value: over)
            .onDrop(of: [.litewrenItem], isTargeted: $over) { _ in withAnimation(Motion.glide) { browser.dropOnPage(right: right) } }
    }
}

private struct SplitView: View {
    @EnvironmentObject var browser: Browser
    let split: Split
    @State private var start: [Double]?
    private let gap = 8.0, strip = 40.0

    var body: some View {
        GeometryReader { g in
            let n = split.tabs.count
            let open = split.tabs.indices.filter { !split.minimized.contains(split.tabs[$0]) }
            let space = max(g.size.width - gap * Double(n + 1) - strip * Double(n - open.count), 1)
            let total = open.reduce(0) { $0 + split.weights[$1] }
            HStack(spacing: 0) {
                ForEach(Array(split.tabs.enumerated()), id: \.element) { i, id in
                    if let tab = browser.tab(id) {
                        let small = split.minimized.contains(id)
                        Group { if small { MiniPane(tab: tab) } else { Pane(tab: tab) } }
                            .frame(width: small ? strip : max(space * split.weights[i] / total, 1))
                    }
                    if i < n - 1 { divider(i, space: space, total: total) }
                }
            }
            .padding(.horizontal, gap)
        }
        .padding(.bottom, gap)
    }

    private func divider(_ i: Int, space: Double, total: Double) -> some View {
        Color.clear.frame(width: gap).contentShape(.rect)
            .onHover { ($0 ? NSCursor.resizeLeftRight : .arrow).set() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    guard !split.minimized.contains(split.tabs[i]), !split.minimized.contains(split.tabs[i + 1]) else { return }
                    let from = start ?? split.weights
                    start = from
                    let pair = from[i] + from[i + 1], least = min(total * 0.12, pair / 2)
                    var w = from
                    w[i] = min(max(from[i] + g.translation.width / space * total, least), pair - least)
                    w[i + 1] = pair - w[i]
                    browser.resizeSplit(i, weights: w)
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count: 2) { withAnimation(Motion.glide) { browser.resizeSplit(i, weights: split.weights.map { _ in 1 }) } }
            .help("Drag to resize, double-click to even out")
    }
}

private struct Pane: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var tab: Tab
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                SiteIcon(image: tab.icon ?? browser.icon(for: tab.url), url: tab.url, size: 14).padding(.trailing, 5)
                Text(tab.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                IconButton(icon: "minus", help: "Minimize Pane") { withAnimation(Motion.glide) { browser.minimize(tab.id) } }
                IconButton(icon: "xmark", help: "Remove from Split") { withAnimation(Motion.glide) { browser.leaveSplit(tab.id) } }
            }
            .font(.system(size: 12)).padding(.leading, 10).padding(.trailing, 2).frame(height: 30)
            .contentShape(.rect).onTapGesture { browser.select(tab) }
            TabPage(tab: tab, corners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        }
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 1).allowsHitTesting(false) }
    }
}

private struct MiniPane: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var tab: Tab
    var body: some View {
        VStack { SiteIcon(image: tab.icon ?? browser.icon(for: tab.url), url: tab.url, size: 17).padding(.top, 11); Spacer() }
            .frame(maxWidth: .infinity).background(.primary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect).onTapGesture { withAnimation(Motion.glide) { browser.select(tab) } }.help("Restore \(tab.title)")
            .accessibilityLabel("Restore \(tab.title)").accessibilityAddTraits(.isButton)
    }
}

private struct TabPage: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var tab: Tab
    let corners: CACornerMask
    var body: some View {
        ZStack(alignment: .top) {
            if let web = tab.web { PageView(web: web, tab: tab, browser: browser, corners: corners, active: browser.currentID == tab.id) } else { Color.clear }
            if let f = tab.failure {
                VStack(spacing: 10) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 34)).foregroundStyle(.secondary)
                    Text("This page didn’t open").font(.title2.weight(.semibold))
                    Text(f).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Try Again") { tab.reload() }.controlSize(.large).padding(.top, 6)
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(bottomLeadingRadius: corners.contains(.layerMinXMinYCorner) ? 12 : 0, bottomTrailingRadius: corners.contains(.layerMaxXMinYCorner) ? 12 : 0))
            }
        }
    }
}

/// Floating capsules: navigation, the address, page tools and search.
private struct Toolbar: View {
    @EnvironmentObject var browser: Browser
    let inset: Bool
    var body: some View {
        HStack(spacing: 14) {
            if inset { Island { IconButton(icon: "sidebar.left", help: "Show Sidebar (⌘\\)") { browser.saved.sidebar = true } } }
            if let tab = browser.current {
                NavButtons(tab: tab)
                Spacer(minLength: 0)
                AddressPill(tab: tab).frame(minWidth: 130, maxWidth: 400)
                Spacer(minLength: 0)
                Island {
                    IconButton(icon: "eye.slash", help: "Hide Distracting Items (⇧⌘H)", active: browser.picking) { browser.picking ? browser.endPicking() : browser.startPicking() }
                    let hidden = browser.hiddenRules(tab.url).count
                    if hidden > 0, !browser.picking {
                        IconButton(icon: "arrow.uturn.backward", help: "Show All Hidden Items (\(hidden))") { withAnimation(Motion.glide) { browser.showAllHidden() } }
                    }
                    IslandDivider()
                    IconButton(icon: "rectangle.split.2x1", help: "Add to Split (⌃⇧=)", active: browser.split(of: tab.id) != nil) { browser.showCommand(.split) }
                }
                Island {
                    ShareLink(item: tab.url) { Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .medium)).foregroundStyle(.primary.opacity(0.75)).frame(width: 34, height: 28).contentShape(.capsule) }
                        .buttonStyle(PressStyle()).help("Share").accessibilityLabel("Share")
                    PageMenu(tab: tab)
                }
            } else { Spacer() }
            Island {
                if inset { IconButton(icon: "plus", help: "New Tab (⌘T)") { browser.newTab() } }
                IconButton(icon: "magnifyingglass", help: "Search Tabs (⇧⌘A)") { browser.showCommand(.tabs) }
            }
        }
        .font(.system(size: 13)).padding(.leading, inset ? 100 : 8).padding(.trailing, 10).frame(height: 54)
        .overlay(alignment: .bottom) { if browser.current != nil { Divider() } }
    }
}

private struct StartPage: View {
    @EnvironmentObject var browser: Browser
    var body: some View {
        // The latest visit to each site that is not already pinned.
        var seen = Set(browser.saved.pins.compactMap { siteKey($0.url) })
        let recent = browser.history.prefix(200).filter { siteKey($0.url).map { seen.insert($0).inserted } ?? false }.prefix(6)
        let idle = browser.commandText.isEmpty
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 34) {
                    if browser.isPrivate {
                        VStack(spacing: 12) {
                            Label("Private Window", systemImage: "eyeglasses").font(.title2.weight(.semibold))
                            Text("History, cookies and tabs are forgotten when you close this window. Files you download are kept, and websites and your network can still see your visits.")
                                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                        }
                    }
                    CommandPanel(inline: true)
                    if idle, !browser.saved.pins.isEmpty {
                        section("Favourites") { ForEach(Array(browser.saved.pins.prefix(12).enumerated()), id: \.element.id) { i, p in StartTile(url: p.url, title: p.title) { browser.openPin(p) }.arrive(i) } }
                    }
                    if idle, !recent.isEmpty {
                        section("Recently Visited") { ForEach(Array(recent.enumerated()), id: \.element.url) { i, v in StartTile(url: v.url, title: v.title) { browser.go(v.url) }.arrive(i + 3) } }
                    }
                }
                .frame(maxWidth: 580).padding(.horizontal, 24).padding(.bottom, 30)
                .frame(maxWidth: .infinity).padding(.top, g.size.height * 0.2)
            }.scrollIndicators(.never)
        }
    }
    private func section(_ title: String, @ViewBuilder _ tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4).accessibilityAddTraits(.isHeader)
                Divider()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 16, content: tiles)
        }
    }
}

private struct StartTile: View {
    @EnvironmentObject var browser: Browser
    @Environment(\.colorScheme) private var scheme
    let url: URL, title: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                SiteIcon(image: browser.icon(for: url), url: url, size: 30).frame(width: 60, height: 60)
                    .background(.white.opacity(scheme == .dark ? 0.1 : 0.85), in: .rect(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(over ? 0.18 : 0.1), radius: over ? 9 : 3, y: over ? 4 : 1)
                    .scaleEffect(over ? 1.06 : 1).animation(Motion.pop, value: over)
                Text(title).font(.system(size: 11)).lineLimit(1).frame(maxWidth: .infinity)
            }.contentShape(.rect)
        }.buttonStyle(PressStyle()).onHover { over = $0 }.help(url.absoluteString)
    }
}

private struct NavButtons: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var tab: Tab
    var body: some View {
        Island {
            IconButton(icon: "chevron.left", help: "Back (⌘[)") { tab.web?.goBack() }.disabled(!tab.canGoBack).opacity(tab.canGoBack ? 1 : 0.35)
            IslandDivider()
            IconButton(icon: "chevron.right", help: "Forward (⌘])") { tab.web?.goForward() }.disabled(!tab.canGoForward).opacity(tab.canGoForward ? 1 : 0.35)
        }
        if let p = browser.pin(of: tab), p.url != tab.url { Island { IconButton(icon: "pin", help: "Back to Pinned Page (⌘↩)") { browser.returnToPin() } } }
    }
}

/// The site name and reload, with loading progress along the bottom edge.
private struct AddressPill: View {
    @EnvironmentObject var browser: Browser
    @ObservedObject var tab: Tab
    var body: some View {
        Island {
          ZStack {
            Button { browser.showCommand(.current) } label: {
                HStack(spacing: 6) {
                    if tab.url.scheme == "http" { Text("Not Secure").foregroundStyle(.secondary) }
                    Text(siteKey(tab.url) ?? tab.url.absoluteString).truncationMode(.head)
                    if browser.isPaused(tab.url) { Image(systemName: "shield.slash").font(.system(size: 11)).foregroundStyle(.secondary).help("Ad blocking is paused on this site") }
                }
                .lineLimit(1).padding(.horizontal, 34).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
            }.buttonStyle(.plain).help(tab.url.absoluteString).accessibilityLabel("Address, \(siteKey(tab.url) ?? "")")
            HStack {
                Spacer()
                IconButton(icon: tab.loading ? "xmark" : "arrow.clockwise", help: tab.loading ? "Stop" : "Reload (⌘R)") {
                    if tab.loading { tab.web?.stopLoading() } else { tab.reload() }
                }
            }
          }
        }
        .overlay(alignment: .bottomLeading) {
            GeometryReader { g in Rectangle().fill(Color.accentColor).frame(width: g.size.width * tab.progress) }
                .frame(height: 2).mask(alignment: .bottom) { Capsule().frame(height: 36) }.opacity(tab.loading ? 1 : 0)
                .animation(.easeOut(duration: 0.25), value: tab.progress).animation(.easeOut(duration: 0.3), value: tab.loading)
                .allowsHitTesting(false)
        }
    }
}

private struct PageMenu: View {
    @EnvironmentObject var browser: Browser
    let tab: Tab
    var body: some View {
        let hidden = browser.hiddenRules(tab.url).count
        Menu {
            Button("Hide Distracting Items…", systemImage: "eye.slash") { browser.startPicking() }
            if hidden > 0 { Button("Show Hidden Items (\(hidden))", systemImage: "eye") { browser.showAllHidden() } }
            Divider()
            Button("Find on Page…", systemImage: "magnifyingglass") { browser.startFind() }
            Button("Zoom In", systemImage: "plus.magnifyingglass") { tab.zoom(1.1) }
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { tab.zoom(1 / 1.1) }
            Button("Actual Size", systemImage: "1.magnifyingglass") { tab.zoom(nil) }
            Divider()
            Toggle("Block Ads on \(siteKey(tab.url) ?? "This Site")", isOn: Binding(get: { !browser.isPaused(tab.url) }, set: { _ in browser.togglePause() }))
            Menu("Content Blocking") {
                option("Ads", \.blockAds)
                option("Trackers", \.blockTrackers)
                option("Cookie Notices", \.hideCookies)
            }
            Divider()
            if browser.pin(of: tab) == nil { Button("Add to Favourites", systemImage: "star") { browser.pin(tab) } }
            Button("Copy Link", systemImage: "link") { browser.copyLink() }
            Button("Print…", systemImage: "printer") { tab.printPage() }
        } label: { Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium)) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 34, height: 28).help("Page Menu").accessibilityLabel("Page Menu")
    }
    private func option(_ name: String, _ key: WritableKeyPath<Saved, Bool>) -> some View {
        Toggle(name, isOn: Binding(get: { browser.saved[keyPath: key] }, set: { browser.saved[keyPath: key] = $0; tab.reload() }))
    }
}
