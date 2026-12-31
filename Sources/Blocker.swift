import WebKit

/// Starter block lists compiled into WebKit's native content rules.
@MainActor final class Blocker {
    static let shared = Blocker()
    var store = WKContentRuleListStore.default()!
    private(set) var lists: [String: WKContentRuleList] = [:]

    static let ads = """
    doubleclick.net googlesyndication.com googleadservices.com adservice.google.com 2mdn.net adnxs.com adsrvr.org
    amazon-adsystem.com taboola.com outbrain.com criteo.com criteo.net pubmatic.com rubiconproject.com openx.net
    casalemedia.com indexww.com smartadserver.com adform.net advertising.com media.net bidswitch.net 3lift.com
    sharethrough.com teads.tv yieldmo.com sovrn.com lijit.com gumgum.com contextweb.com 33across.com mgid.com
    revcontent.com adroll.com moatads.com serving-sys.com flashtalking.com zedo.com propellerads.com popads.net
    adcolony.com applovin.com unityads.unity3d.com inmobi.com undertone.com spotxchange.com springserve.com
    adsafeprotected.com doubleverify.com buysellads.com carbonads.com connatix.com kargo.com smaato.net
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    static let trackers = """
    google-analytics.com googletagmanager.com scorecardresearch.com quantserve.com quantcount.com hotjar.com
    mixpanel.com amplitude.com segment.io fullstory.com mouseflow.com crazyegg.com clarity.ms chartbeat.com
    chartbeat.net parsely.com connect.facebook.net bat.bing.com analytics.tiktok.com static.ads-twitter.com
    analytics.twitter.com snap.licdn.com px.ads.linkedin.com ct.pinterest.com bluekai.com krxd.net demdex.net
    everesttech.net omtrdc.net crwdcntrl.net rlcdn.com agkn.com exelator.com tapad.com eyeota.net id5-sync.com
    liadm.com mathtag.com branch.io appsflyer.com adjust.com kochava.com nr-data.net heapanalytics.com
    luckyorange.com inspectlet.com statcounter.com histats.com mc.yandex.ru
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    static let adSelectors = ["ins.adsbygoogle", "[id^=\"google_ads_iframe\"]", "[id^=\"div-gpt-ad\"]",
        "[id^=\"taboola-\"]", ".OUTBRAIN", ".ad-slot", ".ad-banner", ".advertisement"]
    static let cookieSelectors = ["#onetrust-consent-sdk", "#CybotCookiebotDialog", "#CybotCookiebotDialogBodyUnderlay",
        ".qc-cmp2-container", "#didomi-host", "#usercentrics-root", ".fc-consent-root", "#truste-consent-track",
        "[id^=\"sp_message_container\"]", ".osano-cm-window", ".cc-window.cc-banner", "#cookie-law-info-bar",
        "#cookie-notice", "#cookie-banner", ".cookie-banner", ".cookie-consent"]

    static func json(domains: [String], selectors: [String]) -> String {
        var rules: [[String: Any]] = domains.map { d in
            ["trigger": ["url-filter": "^https?://([^/]*\\.)?" + d.replacingOccurrences(of: ".", with: "\\.") + "[:/]",
                         "load-type": ["third-party"],
                         "resource-type": ["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "popup", "document"]],
             "action": ["type": "block"]]
        }
        if !selectors.isEmpty {
            rules.append(["trigger": ["url-filter": ".*"],
                          "action": ["type": "css-display-none", "selector": selectors.joined(separator: ", ")]])
        }
        return String(data: try! JSONSerialization.data(withJSONObject: rules), encoding: .utf8)!
    }

    func compile(_ name: String, _ json: String) async {
        do { lists[name] = try await store.compileContentRuleList(forIdentifier: name, encodedContentRuleList: json) }
        catch { NSLog("Block list \(name) failed: \(error)") }
    }

    func prepare() async {
        guard lists.isEmpty else { return }
        await compile("ads", Self.json(domains: Self.ads, selectors: Self.adSelectors))
        await compile("trackers", Self.json(domains: Self.trackers, selectors: []))
        await compile("cookies", Self.json(domains: [], selectors: Self.cookieSelectors))
    }
}
