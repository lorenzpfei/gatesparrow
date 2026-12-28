import UIKit
import WebKit

struct ScrapedListing: Decodable {
    var name: String?
    var image: String?
    var street: String?
    var locality: String?
    var postal: String?
    var country: String?
    var lat: Double?
    var lng: Double?
    var checkInFrom: String?
    var checkOutUntil: String?

    var isComplete: Bool { name != nil && checkInFrom != nil && checkOutUntil != nil }
}

final class PageScraper: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var urls: [URL] = []
    private var loadedBookingPage = false

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
    }

    static func render(_ url: URL, timeout: Duration = .seconds(12)) async -> ActivityPage.Page? {
        await PageScraper().render(url, timeout: timeout)
    }

    private func render(_ url: URL, timeout: Duration) async -> ActivityPage.Page? {
        attach()
        defer { detach() }
        webView.load(URLRequest(url: url))
        let started = ContinuousClock.now
        var previousLength = 0
        while ContinuousClock.now - started < timeout, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(700))
            _ = try? await webView.callAsyncJavaScript(Self.scroll, contentWorld: .defaultClient)
            let length = try? await webView.callAsyncJavaScript(Self.loadedTextLength, contentWorld: .defaultClient) as? Int
            guard let length, length > Self.minimumTextLength else { continue }
            if length == previousLength { break }
            previousLength = length
        }
        guard previousLength > 0, let url = webView.url,
              let html = try? await webView.callAsyncJavaScript(Self.content, contentWorld: .defaultClient) as? String
        else { return nil }
        return ActivityPage.Page(url: url, html: html)
    }

    private func attach() {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
        window?.insertSubview(webView, at: 0)
    }

    private func detach() {
        webView.stopLoading()
        webView.removeFromSuperview()
    }

    func scrape(_ url: URL, timeout: Duration = .seconds(14)) async -> (urls: [URL], listing: ScrapedListing?) {
        attach()
        defer { detach() }
        urls = [url]
        webView.load(URLRequest(url: url))
        let started = ContinuousClock.now
        var best: ScrapedListing?
        while ContinuousClock.now - started < timeout {
            try? await Task.sleep(for: .milliseconds(700))
            record(webView.url)
            _ = try? await webView.callAsyncJavaScript(Self.scroll, contentWorld: .defaultClient)
            if let listing = await read(requireLodging: true) {
                best = listing
                if listing.isComplete { break }
            }
        }
        if let best { return (urls, best) }
        return (urls, await read(requireLodging: false))
    }

    private func read(requireLodging: Bool) async -> ScrapedListing? {
        let result = try? await webView.callAsyncJavaScript(Self.script, arguments: ["strict": requireLodging], contentWorld: .defaultClient)
        guard let json = result as? String, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ScrapedListing.self, from: data)
    }

    private func record(_ url: URL?) {
        guard let url, urls.last != url else { return }
        urls.append(url)
        // Booking.com shows an "open in the app" page for URLs with its app parameters; the bare hotel page with dates renders normally.
        if !loadedBookingPage, let page = StayLinks.bookingHotelPage(in: url), var components = URLComponents(url: page.url, resolvingAgainstBaseURL: false) {
            loadedBookingPage = true
            components.queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { ["checkin", "checkout"].contains($0.name) }
            if let clean = components.url, clean != url { webView.load(URLRequest(url: clean)) }
        }
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        record(webView.url)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        record(webView.url)
    }

    private static let minimumTextLength = 200

    private static let loadedTextLength = """
    return document.readyState === "complete" ? (document.body?.innerText ?? "").length : 0;
    """

    private static let content = """
    const page = document.documentElement.cloneNode(true);
    page.querySelectorAll('script:not([type="application/ld+json"]), style, svg').forEach(element => element.remove());
    return page.outerHTML.slice(0, 1000000);
    """

    private static let scroll = """
    window.scrollBy(0, 1200);
    for (const el of document.querySelectorAll("main, div, section")) {
      if (el.scrollHeight > el.clientHeight + 200 && /(auto|scroll)/.test(getComputedStyle(el).overflowY)) el.scrollTop += 1200;
    }
    """

    private static let script = """
    const types = ["Hotel", "LodgingBusiness", "VacationRental", "Apartment", "House", "Resort", "Hostel", "BedAndBreakfast", "Motel"];
    const items = [...document.querySelectorAll('script[type="application/ld+json"]')]
      .flatMap(s => { try { const v = JSON.parse(s.textContent); return Array.isArray(v) ? v : (v["@graph"] ?? [v]); } catch { return []; } });
    const lodging = items.find(o => types.includes(o?.["@type"]));
    const og = p => document.querySelector(`meta[property="${p}"]`)?.content || null;
    if (!lodging && (strict || !og("og:title"))) return null;
    const html = document.documentElement.innerHTML;
    const text = document.body?.innerText ?? "";
    const range = key => html.match(new RegExp(`"${key}":\\\\{[^}]*?"fromFormatted":"(\\\\d{1,2}:\\\\d{2})"[^}]*?"untilFormatted":"(\\\\d{1,2}:\\\\d{2})"`));
    const time = value => value ? value.replace(".", ":").padStart(5, "0") : null;
    const a = lodging?.address ?? {};
    const country = typeof a.addressCountry === "string" ? a.addressCountry : a.addressCountry?.name;
    let lat = lodging?.geo?.latitude ?? lodging?.latitude;
    let lng = lodging?.geo?.longitude ?? lodging?.longitude;
    const center = String(lodging?.hasMap ?? "").match(/center=(-?[\\d.]+),(-?[\\d.]+)/);
    if (lat == null && center) { lat = center[1]; lng = center[2]; }
    const image = Array.isArray(lodging?.image) ? lodging.image[0] : (typeof lodging?.image === "string" ? lodging.image : lodging?.image?.url);
    return JSON.stringify({
      name: lodging?.name ?? og("og:title"),
      image: og("og:image") ?? image ?? null,
      street: a.streetAddress ?? null,
      locality: a.addressLocality ?? null,
      postal: a.postalCode ?? null,
      country: country ?? null,
      lat: lat == null ? null : Number(lat),
      lng: lng == null ? null : Number(lng),
      checkInFrom: time(range("checkinTimeRange")?.[1] ?? text.match(/check-?in\\s*(?:ab|nach|after|from)\\s*(\\d{1,2}[:.]\\d{2})/i)?.[1]),
      checkOutUntil: time(range("checkoutTimeRange")?.[2] ?? text.match(/check-?out\\s*(?:bis|vor|before|by|until)\\s*(\\d{1,2}[:.]\\d{2})/i)?.[1]),
    });
    """
}
