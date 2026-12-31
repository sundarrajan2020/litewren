import SwiftUI
import WebKit
import Combine

private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var tab: Tab?
    init(_ tab: Tab) { self.tab = tab }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { tab?.receive(m) }
}

/// Reports clicks, so clicking a split pane makes it the current tab.
final class PageWebView: WKWebView {
    var onClick: (() -> Void)?
    override func mouseDown(with e: NSEvent) { onClick?(); super.mouseDown(with: e) }
}

/// Holds a web view. While the sidebar slides, the page is laid out once at its widest and
/// uncovered or covered, instead of being laid out again on every frame.
final class PageContainer: NSView {
    weak var browser: Browser?
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); fit() }
    func hold(_ web: WKWebView) {
        subviews.forEach { $0.removeFromSuperview() }
        web.autoresizingMask = []
        web.frame = bounds
        addSubview(web)
        fit()
    }

    func fit() {
        guard let web = subviews.first else { return }
        var f = bounds
        if let browser, browser.settling, web.frame.width > 0, browser.split(of: browser.currentID) == nil {
            f.size.width = f.width > web.frame.width + 0.5 ? max(window?.contentView?.bounds.width ?? 0, f.width) : web.frame.width
        }
        if web.frame != f { web.frame = f }
    }
}

@MainActor final class Tab: NSObject, ObservableObject, Identifiable {
    let id: UUID
    var pinID: UUID?
    var groupID: UUID?
    @Published var url: URL
    @Published var title: String
    @Published var icon: NSImage?
    @Published var progress = 1.0
    @Published var loading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var failure: String?
    @Published private(set) var web: WKWebView?
    var lastActive = Date.now
    /// The view currently showing this tab's page.
    weak var host: PageContainer?
    /// Every layout that could show it; two exist briefly while one replaces another.
    let hosts = NSHashTable<PageContainer>.weakObjects()

    private weak var browser: Browser?
    private var watchers: Set<AnyCancellable> = []
    private var restore: Any?
    private var iconSite: String?
    private var requested: URL?
    private var dialogs = 0, muted = false, dialogSite: String?
    private var crashes: [Date] = []
    private static let world = WKContentWorld.world(name: "Litewren")

    init(url: URL, title: String, browser: Browser) {
        id = UUID(); self.url = url; self.title = title; self.browser = browser
    }

    init(saved s: SavedTab, browser: Browser) {
        id = s.id ?? UUID(); url = s.url; title = s.title; pinID = s.pin; groupID = s.group; self.browser = browser
    }

    var saved: SavedTab { SavedTab(id: id, url: url, title: title, pin: pinID, group: groupID) }
    /// Back/forward list and scroll position, whether the tab is awake or asleep.
    var state: Any? {
        get { web?.interactionState ?? restore }
        set { restore = newValue }
    }

    // MARK: Lifecycle

    /// Creates the web view if the tab is asleep. Popups pass in WebKit's own configuration.
    @discardableResult func wake(popup: WKWebViewConfiguration? = nil) -> WKWebView {
        if let web { return web }
        let config = popup ?? WKWebViewConfiguration()
        if popup == nil, let browser { config.websiteDataStore = browser.dataStore }
        let content = WKUserContentController()
        content.add(WeakHandler(self), contentWorld: Self.world, name: "litewren")
        config.userContentController = content
        config.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        config.preferences.isElementFullscreenEnabled = true
        // New windows only in answer to a click.
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let w = PageWebView(frame: .zero, configuration: config)
        w.isInspectable = true
        w.onClick = { [weak self] in
            guard let self, let b = browser, b.currentID != id, b.split(of: id) != nil else { return }
            b.select(self)
        }
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        watch(w)
        web = w
        prepare(for: url)
        if let restore { w.interactionState = restore; self.restore = nil }
        else if popup == nil { w.load(URLRequest(url: url)) }
        return w
    }

    private func watch(_ w: WKWebView) {
        watchers = []
        w.publisher(for: \.url).sink { [weak self] u in if let u, u.scheme != "about" { self?.url = u } }.store(in: &watchers)
        w.publisher(for: \.title).sink { [weak self] t in
            guard let self, let t, !t.isEmpty else { return }
            title = t
            browser?.scheduleSave()
            // The head has been read by now, so there is no need to wait for the whole page.
            if web?.isLoading == true { loadIcon(early: true) }
        }.store(in: &watchers)
        w.publisher(for: \.estimatedProgress).sink { [weak self] in self?.progress = $0 }.store(in: &watchers)
        w.publisher(for: \.isLoading).sink { [weak self] in self?.loading = $0 }.store(in: &watchers)
        w.publisher(for: \.canGoBack).sink { [weak self] in self?.canGoBack = $0 }.store(in: &watchers)
        w.publisher(for: \.canGoForward).sink { [weak self] in self?.canGoForward = $0 }.store(in: &watchers)
    }

    func sleep() {
        restore = web?.interactionState
        discard()
    }

    func discard() {
        watchers = []
        web?.stopLoading()
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.removeFromSuperview()
        web = nil
        loading = false
    }

    /// Playing media, using the camera or mic, or still loading: leave it alone.
    func isBusy() async -> Bool {
        guard let web else { return false }
        if web.isLoading || web.cameraCaptureState != .none || web.microphoneCaptureState != .none { return true }
        return await web.requestMediaPlaybackState() == .playing
    }

    // MARK: Actions

    func load(_ u: URL) {
        failure = nil
        url = u
        if web == nil { restore = nil; wake() } else { web?.load(URLRequest(url: u)) }
    }

    func reload() {
        failure = nil
        guard let web else { wake(); return }
        prepare(for: url)
        if web.url == nil || web.url != url { web.load(URLRequest(url: url)) } else { web.reload() }
    }

    func zoom(_ factor: Double?) {
        guard let web else { return }
        web.pageZoom = factor.map { min(max(web.pageZoom * $0, 0.5), 3) } ?? 1
    }

    func hardReload() { failure = nil; prepare(for: url); web?.reloadFromOrigin() }

    func printPage() {
        guard let web, let window = web.window else { return }
        let op = web.printOperation(with: .shared)
        op.view?.frame = web.bounds
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func run(_ js: String) {
        web?.evaluateJavaScript(js, in: nil, in: Self.world) { result in
            if case .failure(let e) = result { NSLog("Litewren script: \(e.localizedDescription)") }
        }
    }

    // MARK: Per-site rules

    private var applyCall: String {
        let rules = browser?.hiddenRules(url) ?? []
        let json = (try? JSONEncoder().encode(rules)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return "__litewren.apply(\(json))"
    }

    private func prepare(for target: URL) {
        guard let c = web?.configuration.userContentController, let browser else { return }
        c.removeAllContentRuleLists()
        browser.activeLists(for: target).forEach(c.add)
        let json = (try? JSONEncoder().encode(browser.hiddenRules(target))).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        c.removeAllUserScripts()
        c.addUserScript(WKUserScript(source: PickerScript.script + "\n__litewren.apply(\(json));",
                                     injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
    }

    func applyHidden() { if web != nil { run(applyCall) } }

    func receive(_ m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, let body = m.body as? [String: String], let browser else { return }
        switch body["type"] {
        case "hide":
            guard browser.picking, browser.currentID == id, let s = body["selector"], s.count < 4000 else { return }
            let path = body["path"].flatMap { $0.isEmpty ? nil : $0 }
            browser.addHidden(HiddenRule(selector: s, path: path), for: url)
            sendColours(body)
        case "done": browser.picking = false
        default: break
        }
    }

    /// Pictures the item being hidden and hands its colours, one per grain of dust, back to the page.
    private func sendColours(_ body: [String: String]) {
        func number(_ k: String) -> Double? { body[k].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
        guard let web, web.magnification == 1, let id = body["id"].flatMap(Int.init), let x = number("x"), let y = number("y"), let w = number("w"), let h = number("h"),
              let cols = body["cols"].flatMap(Int.init), let rows = body["rows"].flatMap(Int.init), 1...7000 ~= cols, 1...7000 ~= rows, cols * rows <= 20000 else { return }
        let zoom = web.pageZoom
        let area = CGRect(x: x * zoom, y: y * zoom, width: w * zoom, height: h * zoom).intersection(web.bounds)
        guard !area.isEmpty else { return }
        let config = WKSnapshotConfiguration()
        config.rect = area
        web.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self, let image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let c = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.interpolationQuality = .medium
            c.draw(image, in: CGRect(x: 0, y: 0, width: cols, height: rows))
            guard let data = c.data else { return }
            run("__litewren.dust(\(id),'\(Data(bytes: data, count: cols * rows * 4).base64EncodedString())')")
        }
    }

    private func loadIcon(early: Bool = false) {
        guard let web, let site = siteKey(url), site != iconSite else { return }
        let page = url
        web.evaluateJavaScript("(document.querySelector('link[rel~=\"icon\"]')||{}).href||''", in: nil, in: Self.world) { [weak self] r in
            let link = (try? r.get()) as? String ?? ""
            if early, link.isEmpty { return }
            guard let u = link.isEmpty ? URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL : URL(string: link),
                  ["http", "https", "data"].contains(u.scheme) else { return }
            Task { @MainActor in
                guard let session = self?.browser?.session else { return }
                let data = try? await session.data(from: u).0
                guard let self, siteKey(self.url) == site else { return }
                self.iconSite = site
                if let data { self.browser?.storeIcon(data, for: site) }
                self.icon = self.browser?.icon(for: page)
            }
        }
    }
}

// MARK: - Navigation

extension Tab: WKNavigationDelegate {
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url, let scheme = u.scheme?.lowercased() else { return decisionHandler(.cancel) }
        if a.navigationType == .linkActivated, a.modifierFlags.contains([.shift, .option]), ["http", "https"].contains(scheme) {
            decisionHandler(.cancel)
            browser?.openInSplit(u)
            return
        }
        if a.shouldPerformDownload { return decisionHandler(.download) }
        if !["http", "https", "about", "blob", "data", "javascript"].contains(scheme) {
            decisionHandler(.cancel)
            if a.navigationType == .linkActivated, scheme != "file" { askToOpen(u) }
            return
        }
        if a.navigationType == .linkActivated, a.modifierFlags.contains(.command), ["http", "https"].contains(scheme) {
            decisionHandler(.cancel)
            browser?.open(u, background: !a.modifierFlags.contains(.shift))
            return
        }
        // A whole page made from a data link has no address to show, which suits only impostors.
        if scheme == "data", a.targetFrame?.isMainFrame != false { return decisionHandler(.cancel) }
        if a.targetFrame?.isMainFrame == true { prepare(for: u); requested = u }
        decisionHandler(.allow)
    }

    private func askToOpen(_ u: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: u) else { return }
        let alert = NSAlert()
        alert.messageText = "Open this link in \(app.deletingPathExtension().lastPathComponent)?"
        alert.informativeText = String(u.absoluteString.prefix(200))
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(u) }
    }

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let attachment = (r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?
            .lowercased().hasPrefix("attachment") ?? false
        decisionHandler(attachment || !r.canShowMIMEType ? .download : .allow)
    }

    func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { d.delegate = browser?.downloads }
    func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = browser?.downloads }

    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) {
        failure = nil
    }

    func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
        // WebKit refuses some ports without an error: it just commits a blank page.
        if w.url?.scheme == "about", let requested, requested.scheme != "about" {
            url = requested
            failure = "The address was blocked for security reasons."
        }
        if browser?.currentID == id { browser?.picking = false }
        if siteKey(url) != iconSite { icon = nil; iconSite = nil }
        if siteKey(url) != dialogSite { dialogs = 0; muted = false; dialogSite = siteKey(url) }
        applyHidden()
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        browser?.record(url, title)
        applyHidden()
        loadIcon()
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let e = e as NSError
        // Cancelled, or handed over to a download.
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        if let u = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL { url = u }
        failure = e.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        guard browser?.currentID == id else { return sleep() }
        browser?.picking = false
        // Reload once or twice, but never keep restarting a page that cannot run.
        crashes = crashes.filter { $0.timeIntervalSinceNow > -30 } + [.now]
        if crashes.count > 2 { crashes = []; failure = "This page keeps closing unexpectedly." } else { w.reload() }
    }
}

// MARK: - Popups and dialogs

extension Tab: WKUIDelegate {
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let browser else { return nil }
        let u = a.request.url ?? URL(string: "about:blank")!
        let tab = Tab(url: u, title: siteKey(u) ?? "New Tab", browser: browser)
        if pinID == nil { tab.groupID = groupID }
        let view = tab.wake(popup: c)
        browser.insert(tab)
        browser.select(tab)
        return view
    }

    func webViewDidClose(_ w: WKWebView) { browser?.close(self) }

    private func dialog(_ text: String, _ frame: WKFrameInfo, cancel: Bool, field: NSTextField? = nil) -> Bool {
        if muted { return false }
        dialogs += 1
        let alert = NSAlert()
        alert.showsSuppressionButton = dialogs > 1
        alert.suppressionButton?.title = "Don’t let this site show more messages"
        alert.messageText = "\(frame.securityOrigin.host.isEmpty ? "This page" : frame.securityOrigin.host) says"
        alert.informativeText = String(text.prefix(2000))
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        let ok = alert.runModal() == .alertFirstButtonReturn
        muted = dialogs > 1 && alert.suppressionButton?.state == .on
        return ok
    }

    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        _ = dialog(m, f, cancel: false); completionHandler()
    }

    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        completionHandler(dialog(m, f, cancel: true))
    }

    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText: String?, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        completionHandler(dialog(p, f, cancel: true, field: field) ? field.stringValue : nil)
    }

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.canChooseDirectories = p.allowsDirectories
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }
}
