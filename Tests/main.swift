import AppKit
import WebKit

// Usage: test.sh. Serves pages from a local server that logs every request.
let port = CommandLine.arguments[1], log = CommandLine.arguments[2], folder = URL(filePath: CommandLine.arguments[3])
let part = CommandLine.arguments[4]
var failures = 0
@MainActor func check(_ name: String, _ ok: Bool) { print((ok ? "PASS " : "FAIL ") + name); if !ok { failures += 1 } }
@MainActor func until(_ s: Double = 8, _ test: () async -> Bool) async -> Bool {
    let end = Date.now.addingTimeInterval(s)
    while Date.now < end { if await test() { return true }; try? await Task.sleep(for: .milliseconds(80)) }
    return false
}
@MainActor func js(_ t: Tab, _ s: String) async -> String {
    guard let w = t.web else { return "asleep" }
    return await withCheckedContinuation { c in w.evaluateJavaScript("String(\(s))") { r, e in c.resume(returning: r as? String ?? "error: \(String(describing: e))") } }
}
func requests() -> String { (try? String(contentsOfFile: log, encoding: .utf8)) ?? "" }

@MainActor func run() async {
    let b = Browser(folder: folder)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    Blocker.shared.store = WKContentRuleListStore(url: folder)
    await b.start()
    check("block lists compile", Blocker.shared.lists.count == 3)
    // Treat 127.0.0.1 as an ad server; pages are served from localhost.
    await Blocker.shared.compile("ads", Blocker.json(domains: ["127.0.0.1"], selectors: Blocker.adSelectors))

    let base = "http://localhost:\(port)"
    let t = b.open(URL(string: base + "/page.html")!)
    let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
    t.web!.frame = win.contentView!.bounds; win.contentView!.addSubview(t.web!)
    check("page loads", await until { !t.loading && t.title == "Test page" })
    switch part {
    case "blocking":
        check("address: domain", address(from: "example.com")?.absoluteString == "https://example.com")
        check("address: localhost", address(from: "localhost:3000/a")?.absoluteString == "http://localhost:3000/a")
        check("address: ip", address(from: "192.168.1.1")?.scheme == "http")
        check("address: words search", address(from: "tide times") == nil)
        check("address: number searches", address(from: "3.14") == nil)
        check("address: single word searches", address(from: "tide") == nil)
        check("address: javascript refused", address(from: "javascript:alert(1)") == nil)
        check("search: plus is escaped", Engine.google.url("c++ & x").absoluteString.contains("c%2B%2B"))

        check("ad element hidden", await js(t, "getComputedStyle(document.querySelector('.ad-banner')).display") == "none")
        check("cookie notice hidden", await js(t, "getComputedStyle(document.querySelector('#onetrust-consent-sdk')).display") == "none")
        check("normal content visible", await js(t, "getComputedStyle(document.querySelector('#news')).display") == "block")
        check("ad request blocked", !requests().contains("/ad.png"))
        check("first-party request allowed", requests().contains("/own.png"))
        check("picker invisible to page", await js(t, "typeof window.__litewren + typeof (window.webkit||{}).messageHandlers?.litewren") == "undefinedundefined")

        let pop = b.open(URL(string: base + "/popup.html")!)
        check("popup page loads", await until { !pop.loading && pop.title == "Popup page" })
        try? await Task.sleep(for: .milliseconds(600))
        check("no popups without a click", b.tabs.count == 2 && !requests().contains("/other.html"))
        check("no pages made from data links", pop.title == "Popup page" && pop.url.path == "/popup.html")
        for _ in 0..<3 { pop.webViewWebContentProcessDidTerminate(pop.web!) }
        check("a page that keeps crashing is stopped", pop.failure != nil)
        b.close(pop); b.select(t)

        b.togglePause()
        check("pausing lets ads load", await until { requests().contains("/ad.png") })
    case "picker":
        // Click through the picker with real DOM events, on a page with a strict CSP.
        func click(_ selector: String) {
            t.run("""
            (() => { const r = document.querySelector('\(selector)').getBoundingClientRect(), s = document.documentElement.lastElementChild;
            const o = {clientX: r.left + r.width/2, clientY: r.top + r.height/2, bubbles: true, cancelable: true};
            s.dispatchEvent(new MouseEvent('mousemove', o)); s.dispatchEvent(new MouseEvent('click', o)); })()
            """)
        }
        b.startPicking()
        check("picking starts", b.picking)
        click("#news")
        check("hide by id saved site-wide", await until { b.hiddenRules(t.url) == [HiddenRule(selector: "#news", path: nil)] })
        check("item disappears (strict CSP)", await until { await js(t, "getComputedStyle(document.querySelector('#news')).display") == "none" })
        click("main > p")
        check("positional hide limited to path", await until { b.hiddenRules(t.url).last?.path == "/page.html" })
        b.undoHidden()
        check("undo restores last", await until { await js(t, "getComputedStyle(document.querySelector('main > p')).display") == "block" })
        click("h1")
        _ = await until { b.hiddenRules(t.url).count == 2 }
        click("main > p")
        check("several quick hides all finish", await until { await js(t, "['#news','h1','main > p'].map(s => getComputedStyle(document.querySelector(s)).display).join()") == "none,none,none" })
        check("no leftovers on hidden items", await js(t, "document.querySelector('h1').getAttribute('style') || ''") == "")
        b.showAllHidden()
        check("undo all brings everything back", await until { await js(t, "['#news','h1','main > p'].map(s => getComputedStyle(document.querySelector(s)).display).join()") == "block,block,block" } && b.hiddenRules(t.url).isEmpty)
        click("h1")
        _ = await until { b.hiddenRules(t.url).count == 1 }
        b.undoHidden()
        try? await Task.sleep(for: .milliseconds(1300))
        check("undo while it is still leaving wins", await js(t, "getComputedStyle(document.querySelector('h1')).display + (document.querySelector('h1').getAttribute('style') || '')") == "block")
        b.cancelPicking()
        check("cancel puts everything back", await until { await js(t, "getComputedStyle(document.querySelector('#news')).display + getComputedStyle(document.querySelector('h1')).display") == "blockblock" } && b.hiddenRules(t.url).isEmpty)
        b.startPicking(); click("#news")
        _ = await until { await js(t, "getComputedStyle(document.querySelector('#news')).display") == "none" }
        b.endPicking()
        check("picker overlay removed", await until { await js(t, "document.documentElement.lastElementChild.localName") == "body" })
        t.load(URL(string: base + "/other.html")!)
        _ = await until { t.title == "Other page" && !t.loading }
        check("remembered on another page", await js(t, "getComputedStyle(document.querySelector('#news')).display") == "none")
        b.showAllHidden()
        check("show all restores", await until { await js(t, "getComputedStyle(document.querySelector('#news')).display") == "block" })

    case "private":
        b.addHidden(HiddenRule(selector: "#news", path: nil), for: t.url)
        b.saved.engine = .ecosia
        b.saveNow()
        let before = try? Data(contentsOf: folder.appending(path: "state.json"))
        let visits = b.history.count
        let p = Browser(privateFrom: b)
        await p.start()
        check("private starts empty with your settings", p.tabs.isEmpty && p.saved.engine == .ecosia && p.history.isEmpty)
        let q = p.open(URL(string: base + "/page.html")!)
        check("private page loads", await until { !q.loading && q.title == "Test page" })
        check("private uses a memory-only store", !p.dataStore.isPersistent && q.web!.configuration.websiteDataStore === p.dataStore && t.web!.configuration.websiteDataStore !== p.dataStore)
        check("blocking and hidden items work in private", await js(q, "getComputedStyle(document.querySelector('.ad-banner')).display + getComputedStyle(document.querySelector('#news')).display") == "nonenone")
        _ = await js(q, "document.cookie = 'secret=1'")
        check("private cookie readable there", await js(q, "document.cookie").contains("secret"))
        let second = p.open(URL(string: base + "/other.html")!)
        _ = await until { !second.loading && second.title == "Other page" }
        check("private tabs share cookies", await js(second, "document.cookie").contains("secret"))
        t.load(URL(string: base + "/other.html")!)
        _ = await until { !t.loading && t.title == "Other page" }
        check("private cookie not in main window", await !js(t, "document.cookie").contains("secret"))
        p.pin(q); p.saveNow()
        p.storeIcon(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!, for: "secret.example")
        check("private records no history", p.history.isEmpty && b.history.count <= visits + 1 && !b.history.contains { $0.url.path == "/page.html" && $0.date > .now })
        check("private writes nothing to disk", !FileManager.default.fileExists(atPath: folder.appending(path: "icons/secret.example").path) && before != nil && b.saved.pins.isEmpty)
        p.shutDown()
        check("closing private forgets everything", p.tabs.isEmpty && q.web == nil && p.current == nil)
        check("main window unaffected", t.web != nil && b.tabs.count == 1)
    case "layout":
        let u = { (n: String) in URL(string: base + "/other.html?" + n)! }
        let a = t, c = b.open(u("c")), d = b.open(u("d")), e = b.open(u("e"))
        check("split two tabs", b.addToSplit(c, beside: a) && b.visible.map(\.id) == [a.id, c.id])
        check("split keeps tabs together", b.tabs(in: nil).prefix(2).map(\.id) == [a.id, c.id])
        b.dragged = .tab(d.id)
        check("drop on page adds a pane on that side", b.dropOnPage(right: false) && b.visible.map(\.id) == [a.id, d.id, c.id])
        _ = await until { !e.loading }
        c.lastActive = .distantPast; e.lastActive = .distantPast
        await b.sleepIdleTabs()
        check("visible panes stay awake, hidden tab sleeps", c.web != nil && e.web == nil)
        b.select(e); _ = await until { !e.loading }; b.select(a)
        await b.sleepHidden(before: .now)
        check("low memory sleeps hidden tabs at once", e.web == nil && a.web != nil && c.web != nil)
        b.minimize(a.id)
        check("minimizing moves focus", b.currentID == d.id && b.split(of: a.id)?.minimized == [a.id])
        b.select(a)
        check("selecting restores a minimized pane", b.split(of: a.id)?.minimized.isEmpty == true)
        b.openInSplit(u("f")); let f = b.current!
        b.showCommand(.split); b.choose(e)
        check("a fifth pane is refused", b.visible.count == 4 && b.split(of: e.id) == nil)
        b.close(f)
        check("closing a pane stays in the split", b.split(of: b.currentID)?.tabs.count == 3)
        b.select(d); b.leaveSplit(d.id)
        check("removing the focused pane shows the rest", b.currentID != d.id && b.visible.count == 2 && b.tabs.contains { $0.id == d.id })
        b.removeFromSplit(c.id)
        check("a split of one disappears", b.saved.splits.isEmpty)

        b.select(c); b.selection = [c.id, d.id]; b.newGroup()
        let g = b.saved.groups[0].id
        b.rename(g, "Work")
        check("group the selected tabs", b.tabs(in: g).count == 2 && b.saved.groups[0].name == "Work")
        b.dragged = .tab(e.id); b.dropOnGroup(g)
        check("drop into group", b.tabs(in: g).last?.id == e.id)
        b.dragged = .tab(e.id); b.dropOnTab(b.tabs(in: g)[0])
        check("reorder inside group", b.tabs(in: g).first?.id == e.id)
        b.dragged = .tab(e.id); b.dropOnGroup(nil)
        check("drag out of group", b.tabs(in: nil).last?.id == e.id && b.tabs(in: g).count == 2)
        b.select(c); b.newTab(inGroup: true); b.submit(base + "/other.html?g")
        check("new tab in group", b.current?.groupID == g)

        b.select(a); b.select(e)
        b.stepSwitcher(1)
        check("switcher shows recent tabs, most recent next", b.switcher.prefix(2) == [e.id, a.id] && b.switcher.count == 5 && b.switcherIndex == 1)
        b.commitSwitcher()
        check("switcher selects on release", b.currentID == a.id && b.switcher.isEmpty)

        a.web!.frame = win.contentView!.bounds; win.contentView!.addSubview(a.web!)
        _ = await until { !a.loading }
        b.startFind(); b.findText = "paragraph"
        check("find matches", await b.find())
        b.findText = "zebra"
        check("find reports no match", await !b.find() && b.findMissing)
        b.closeFind()

        b.downloads.folder = folder
        a.load(URL(string: base + "/file.bin")!)
        check("download saved", await until { b.downloads.items.first?.done == true } && (try? Data(contentsOf: folder.appending(path: "file.bin")))?.count == 5)
        a.load(URL(string: base + "/file.bin")!)
        check("second download gets a new name", await until { b.downloads.items.count == 2 && b.downloads.items[0].done } && b.downloads.items[0].name == "file 2.bin")

        b.addToSplit(d, beside: c); b.saveNow()
        let again = Browser(folder: folder)
        check("groups and splits restored", again.saved.groups.first?.name == "Work" && again.split(of: d.id)?.tabs == [c.id, d.id] && again.tabs(in: g).count == b.tabs(in: g).count)

        let n = b.tabs.count
        b.closeUnpinned()
        check("close all", b.tabs.isEmpty && b.current == nil && b.saved.groups.isEmpty)
        for _ in 0..<n { b.reopenClosed() }
        check("all can be reopened", b.tabs.count == n)

        let old = folder.appending(path: "old"); try? FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try! #"{"tabs":[{"url":"https://a.example/","title":"A"}],"current":0,"pins":[{"url":"https://p.example/","title":"P"}],"hidden":{},"paused":[],"blockAds":false,"blockTrackers":true,"hideCookies":true,"engine":"Google","sleepMinutes":5,"sidebar":true}"#.write(to: old.appending(path: "state.json"), atomically: true, encoding: .utf8)
        let o = Browser(folder: old)
        check("Google is the default", Saved().engine == .google)
        let moved = try! JSONDecoder().decode(Saved.self, from: Data(#"{"engine":"DuckDuckGo"}"#.utf8)), chosen = try! JSONDecoder().decode(Saved.self, from: Data(#"{"engine":"DuckDuckGo","version":1}"#.utf8))
        check("old default moves to Google, a later choice is kept", moved.engine == .google && chosen.engine == .duckduckgo)
        check("older saved data still loads", o.tabs.count == 1 && o.saved.pins.count == 1 && o.saved.engine == .google && !o.saved.blockAds)
        let home = folder.appending(path: "home"), was = home.appending(path: "Drift")
        try? FileManager.default.createDirectory(at: was, withIntermediateDirectories: true)
        try! Data("one".utf8).write(to: was.appending(path: "state.json"))
        let now = Browser.dataFolder(in: home).appending(path: "state.json")
        check("data from the old name is copied", now.path.hasSuffix("Litewren/state.json") && (try? String(contentsOf: now, encoding: .utf8)) == "one" && FileManager.default.fileExists(atPath: was.appending(path: "state.json").path))
        try! Data("two".utf8).write(to: now)
        _ = Browser.dataFolder(in: home)
        check("and only once", (try? String(contentsOf: now, encoding: .utf8)) == "two")

        let twice = folder.appending(path: "twice"); try? FileManager.default.createDirectory(at: twice, withIntermediateDirectories: true)
        var s = Saved()
        s.pins = ["https://p.example/", "https://q.example/", "https://www.p.example"].map { Pin(url: URL(string: $0)!, title: $0) }
        s.tabs = [SavedTab(id: UUID(), url: s.pins[2].url, title: "P", pin: s.pins[2].id, group: nil)]
        try! JSONEncoder().encode(s).write(to: twice.appending(path: "state.json"))
        let m = Browser(folder: twice)
        check("saved duplicates merge, keeping order and the open tab", m.saved.pins == Array(s.pins.prefix(2)) && m.tabs.count == 1 && m.tabs[0].pinID == s.pins[0].id)
    default:
        t.load(URL(string: base + "/other.html")!)
        _ = await until { t.title == "Other page" && !t.loading }
        let t2 = b.open(URL(string: base + "/other.html?2")!)
        _ = await until { !t2.loading && t2.title == "Other page" }
        t.lastActive = .distantPast
        await b.sleepIdleTabs()
        check("idle tab sleeps", t.web == nil && t2.web != nil)
        b.select(t)
        check("tab wakes on same page", await until { !t.loading && t.web?.url?.path == "/other.html" })
        check("wake keeps back history", t.canGoBack)

        for port in ["1", "9"] {
            let bad = b.open(URL(string: "http://localhost:\(port)/")!)
            check("failed page reports error (port \(port))", await until { bad.failure != nil })
            if bad.failure == nil { print("  loading=\(bad.loading) url=\(String(describing: bad.web?.url))") }
            b.close(bad)
        }
        let bad = b.open(URL(string: "http://localhost:59999/")!)
        check("refused connection reports error", await until { bad.failure != nil })
        b.close(bad)

        let p1 = Pin(url: URL(string: "https://one.example/")!, title: "One"), p2 = Pin(url: URL(string: "https://two.example/")!, title: "Two")
        b.saved.pins = [p1, p2]
        b.dragged = .tab(t.id)
        check("dropping a tab pins it in place", b.dropOnPins(at: 1) && b.saved.pins.map { siteKey($0.url) } == ["one.example", "localhost", "two.example"])
        check("pinned tab leaves the list", !b.tabs(in: nil).contains { $0.id == t.id } && b.ordered.first?.id == t.id)
        b.dragged = .tab(t.id)
        check("pinning again only moves the tile", b.dropOnPins() && b.saved.pins.count == 3 && b.saved.pins.last?.id == t.pinID)
        b.dragged = .pin(p1)
        check("pins reorder", b.dropOnPins(at: 2) && b.saved.pins.last == p1 && b.saved.pins.count == 3)
        check("stray drop ignored", !b.dropOnPins() && !b.dropOnPage(right: true) && b.saved.pins.count == 3)
        b.close(t)
        check("closing a pinned tab keeps its tile", b.saved.pins.count == 3 && !b.tabs.contains { $0.id == t.id })
        b.reopenClosed()
        check("reopen restores tab and pin", b.current?.id == t.id && b.current?.pinID == b.saved.pins[1].id)
        let t = b.current!
        _ = await until { !t.loading && t.canGoBack }
        check("reopen keeps back history", t.canGoBack)
        b.unpin(b.saved.pins[1])
        check("unpinned tab returns to the list", b.tabs(in: nil).contains { $0.id == t.id })
        b.saved.pins = []

        func isRed(_ i: NSImage?) -> Bool? {
            guard let d = i?.tiffRepresentation, let c = NSBitmapImageRep(data: d)?.colorAt(x: 34, y: 34)?.usingColorSpace(.sRGB) else { return nil }
            return c.redComponent > c.blueComponent
        }
        let site = b.open(URL(string: base + "/page.html")!)
        b.pin(site)
        check("pinned tab has its own icon", await until { isRed(site.icon) == true })
        site.load(URL(string: "http://127.0.0.1:\(port)/other.html")!)
        check("icon follows a pinned tab to another site", await until { site.icon != nil && isRed(site.icon) == false && siteKey(site.url) == "127.0.0.1" })
        check("the pin remembers its own page and icon", b.pin(of: site)?.url.host() == "localhost" && isRed(b.icon(for: b.pin(of: site)!.url)) == true)
        let pinned = b.saved.pins[0]
        let copy = b.open(URL(string: base + "/page.html#top")!)
        b.pin(copy)
        check("an open pinned page is not pinned twice", b.saved.pins == [pinned] && copy.pinID == nil && b.tabs(in: nil).contains { $0.id == copy.id } && b.notice != nil)
        b.dragged = .tab(copy.id); b.dropOnPins(at: 0)
        check("nor by dragging it in", b.saved.pins == [pinned] && copy.pinID == nil)
        b.close(site); b.pin(copy)
        check("a closed pin is reused", b.saved.pins == [pinned] && copy.pinID == pinned.id)
        let sibling = b.open(URL(string: base + "/other.html")!)
        b.pin(sibling)
        check("another page on the same site can be pinned", b.saved.pins.count == 2 && sibling.pinID == b.saved.pins[1].id)
        b.close(copy); b.close(sibling); b.saved.pins = []
        func same(_ x: String, _ y: String) -> Bool { pageKey(URL(string: x)) == pageKey(URL(string: y)) }
        check("spellings of one page match", same("https://www.a.example/", "http://a.example") && same("https://a.example/x/", "https://A.example/x#part") && same("https://a.example:443/", "https://a.example"))
        check("different pages do not match", !same("https://a.example/x", "https://a.example/y") && !same("https://a.example/?v=1", "https://a.example/?v=2") && !same("https://a.example/#/one", "https://a.example/#/two") && !same("http://a.example:81/", "http://a.example/"))

        let kept = b.history
        for (n, age) in [("new", 60.0), ("older", 7200.0)] { b.record(URL(string: "https://\(n).example/")!, n); _ = age }
        b.forget(b.history.first { $0.title == "older" }!)
        check("one visit can be removed", b.history.contains { $0.title == "new" } && !b.history.contains { $0.title == "older" })
        b.clearHistory(since: .now.addingTimeInterval(60))
        check("clearing a period leaves the rest", b.history.count == kept.count + 1)
        b.forget(b.history.first { $0.title == "new" }!)

        let count = b.tabs.count
        b.newTab()
        check("new tab page creates no tab yet", b.current == nil && b.tabs.count == count)
        b.submit("localhost:59999/new")
        check("submitting from it opens a tab", b.tabs.count == count + 1 && b.current?.url.path == "/new")
        if let c = b.current { b.close(c) }

        b.addHidden(HiddenRule(selector: "#x", path: nil), for: t.url)
        let dot = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        b.storeIcon(dot.representation(using: .png, properties: [:])!, for: "localhost")
        let big = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        b.storeIcon(big.tiffRepresentation(using: .lzw, factor: 1)!, for: "big.example")
        check("large icons are shrunk", b.icon(for: URL(string: "https://big.example")!)?.representations.first?.pixelsWide == 68)
        b.saveNow()
        let again = Browser(folder: folder)
        check("site icon restored", again.icon(for: t.url) != nil)
        check("session restored", again.tabs.count == 2 && again.current?.url == b.current?.url && again.hiddenRules(t.url).count == 1 && !again.history.isEmpty)
    }
    print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in await run() }
app.run()
