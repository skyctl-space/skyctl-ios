import SwiftUI
import WebKit

/// A page that takes too much memory is stopped by iOS and loaded again, but not for ever.
struct CrashCount {
    private var times: [Date] = []
    /// Counts one more: the third within a minute is one too many.
    mutating func tooMany(at now: Date) -> Bool {
        times = times.filter { now.timeIntervalSince($0) < 60 } + [now]
        return times.count >= 3
    }
}

/// One open box: finds the address that answers, puts the relay in front of plain http, and holds the web view.
@MainActor
final class BoxSession: NSObject, ObservableObject {
    enum Phase { case connecting, open(SavedAddress), failed([Failure]), stopped }
    enum Download { case running(WKDownload, String), done(URL), failed(String) }
    /// An address the box itself told an admin about, offered to be remembered.
    struct Offer: Identifiable { let url: URL; var id: URL { url } }

    @Published private(set) var phase = Phase.connecting
    @Published private(set) var web: WKWebView?
    @Published var download: Download?
    /// Why another download was refused while one is running.
    @Published var refused: String?
    @Published var offer: Offer?
    @Published var question: Question?
    /// What a page's `prompt()` is given to edit, and what the person typed.
    @Published var reply = ""
    struct Question { let text: String; let cancels: Bool; let asksText: Bool; let answer: (Bool) -> Void }
    /// The relay cannot reach the box (its answer was a 502 with `X-SkyCtl-Relay: box-unreachable`); said by a banner over the page, which goes by itself.
    @Published private(set) var boxDown = false

    let boxID: String
    private let store: BoxStore
    /// Where the page opens: a pairing code, or the place a link named.
    private var fragment: String?
    private(set) var relay: Relay?
    private var page: URL?
    /// Blocks every request of the page while the relay's door may be closed (see `pause`).
    private var gate: WKContentRuleList?
    private var watch: Task<Void, Never>?
    /// The page's own document came back as "box not answering": it has to be loaded again when the box is back.
    private var documentLost = false
    /// Asked once: a "No" is kept, by box and address, and forgotten with the box.
    private var declined: [String] { Declined.urls(of: boxID) }
    private var work: Task<Void, Never>?
    private var crashes = CrashCount()
    /// Shows an address in the browser.
    var openOutside: (URL) -> Void = { UIApplication.shared.open($0) }
    /// Shows another box in this app, at a place in its page.
    var openBox: (String, String?) -> Void = { _, _ in }
    private var following: Task<Void, Never>?

    init(boxID: String, store: BoxStore, fragment: String? = nil) { (self.boxID, self.store, self.fragment) = (boxID, store, fragment) }

    func connect() {
        work?.cancel()
        watch?.cancel()
        boxDown = false
        documentLost = false
        crashes = CrashCount()
        phase = .connecting
        closePage()
        work = Task {
            guard let box = store.box(boxID) else { return }
            let result = await Connector.connect(box.addresses.map(\.url), expecting: boxID)
            guard !Task.isCancelled else { return }
            guard let found = result.found else { phase = .failed(result.failures); return }
            await open(store.remember(found.hello, at: found.url))
        }
    }

    private func open(_ address: SavedAddress) async {
        let config = WKWebViewConfiguration()
        // each address has its own cookies and settings, so a sign-in given to one is never sent to another
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: address.id)
        config.allowsInlineMediaPlayback = true
        // how SkyCtl's page knows that it is shown in this app
        config.applicationNameForUserAgent = "SkyCtlApp/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")"
        var target = address.url
        if address.url.scheme == "http" {
            do {
                guard let r = Relay(to: address.url) else { throw URLError(.badURL) }
                let port = try await r.start(preferring: address.relayPort)
                guard !Task.isCancelled else { r.stop(); return }
                // the first port is kept for good: when another app has it today, the page works on another one, and has its settings and its links to other boxes back next time
                if address.relayPort == nil { store.setRelayPort(port, box: boxID, address: address.id) }
                r.onReach = { [weak self] up in Task { @MainActor in self?.reach(up, address) } }
                gate = try? await Self.gateRules()
                relay = r
                target = URL(string: "http://127.0.0.1:\(port)/")!
                let cookie = HTTPCookie(properties: [.name: RequestRewriter.cookie, .value: r.secret, .domain: "127.0.0.1", .path: "/", .sameSitePolicy: HTTPCookieStringPolicy.sameSiteStrict, HTTPCookiePropertyKey("HttpOnly"): "TRUE"])!
                await config.websiteDataStore.httpCookieStore.setCookie(cookie)
            } catch {
                phase = .failed([Failure(url: address.url, reason: error.localizedDescription)])
                return
            }
        }
        let w = WKWebView(frame: .zero, configuration: config)
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.isOpaque = false
        w.backgroundColor = UIColor(Color.skyBackground)
        #if DEBUG
        w.isInspectable = true
        #endif
        page = target
        web = w
        phase = .open(address)
        var first = target
        if let fragment, var c = URLComponents(url: target, resolvingAgainstBaseURL: false) { c.percentEncodedFragment = fragment; first = c.url ?? target }
        fragment = nil // a pairing code works once
        w.load(URLRequest(url: first))
    }

    /// Rules that block every request of the page. Compiled once.
    private static func gateRules() async throws -> WKContentRuleList? {
        try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "skyctl-gate", encodedContentRuleList: #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#)
    }

    /// The app goes to the background: iOS may close the relay's door, and another app could open the same port before ours. The page keeps the
    /// cookies of 127.0.0.1 (they do not know ports), so it must not send a thing until the door is ours again: every request is blocked from here
    /// to `resumed()`. (A web view cannot be paused; a request that is blocked fails at once and the page tries again by itself.)
    func pause() {
        guard relay != nil, let w = web, let gate else { return }
        w.configuration.userContentController.add(gate)
    }

    /// Back from the background: opens the relay's door again if iOS closed it, and only then lets the page send requests. A door that cannot be
    /// opened on its own port (somebody else has it) means a new relay on a new port and the page loaded again from there.
    func resumed() {
        guard case .open(let a) = phase, let r = relay, let w = web else { return }
        Task {
            if !r.isOpen {
                let port = try? await r.start(preferring: page?.port.map(UInt16.init) ?? a.relayPort)
                if port == nil || port.map(Int.init) != page?.port { connect(); return }
            }
            guard w === web else { return }
            if let gate { w.configuration.userContentController.remove(gate) }
        }
    }

    /// The relay says whether the box answered. A page that came back as an error has to be asked for again.
    private func reach(_ up: Bool, _ address: SavedAddress) {
        guard relay != nil else { return }
        if !up {
            boxDown = true
            guard watch == nil || watch?.isCancelled == true else { return }
            // the page tries again by itself; this only notices that the box is back when nothing asks for a moment
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    guard let self, !Task.isCancelled else { return }
                    if (try? await HelloClient.probe(address.url)) != nil { self.recovered(); return }
                }
            }
        } else { recovered() }
    }

    private func recovered() {
        watch?.cancel(); watch = nil
        boxDown = false
        if documentLost { documentLost = false; web?.reload() }
    }

    /// The banner's button: ask the box again now.
    func retry() { documentLost = false; web?.reload() }

    func close() { work?.cancel(); following?.cancel(); watch?.cancel(); watch = nil; closePage() }

    private func closePage() {
        if case .running(let d, _) = download { d.cancel(); download = nil }
        refused = nil
        question?.answer(false)
        question = nil
        web?.stopLoading()
        web = nil
        relay?.stop()
        relay = nil
    }

    func remember(_ o: Offer) { if let box = store.box(boxID) { store.remember(Hello(box_id: box.id, name: box.name, version: nil), at: o.url) }; offer = nil }
    func decline(_ o: Offer) { Declined.add(o.url, to: boxID); offer = nil }

    /// Asks the box, with the page's own sign-in, for its addresses that work away from here. Only an admin gets an answer; everybody else sees nothing.
    private func lookForOtherAddresses(in w: WKWebView) async {
        let js = """
        const get = async (p) => { try { const r = await fetch(p); return r.ok ? await r.json() : null } catch { return null } };
        const [r, s] = await Promise.all([get('/api/remote'), get('/api/secure-address')]);
        const out = [];
        if (s && s.name && s.https && s.https.listening) out.push('https://' + s.name + ':' + s.https.port);
        if (r && r.tailscale && r.tailscale.serving === true && r.tailscale.dns_name) out.push('https://' + r.tailscale.dns_name);
        return out;
        """
        guard let texts = try? await w.callAsyncJavaScript(js, contentWorld: .defaultClient) as? [String], w === web, let box = store.box(boxID) else { return }
        let new = texts.prefix(4).compactMap { BoxAddress.parse($0)?.base }.first { u in
            [.secure, .tailscale].contains(BoxAddress.kind(of: u)) && !declined.contains(u.absoluteString) && !box.addresses.contains { $0.url == u }
        }
        if let new { offer = Offer(url: new) }
    }

    private func isOurs(_ u: URL) -> Bool { u.scheme == page?.scheme && u.host() == page?.host() && u.port == page?.port }
}

extension BoxSession: WKNavigationDelegate, WKUIDelegate {
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        guard let u = w.url, isOurs(u) else { return }
        Task { try? await Task.sleep(for: .seconds(4)); await lookForOtherAddresses(in: w) }
        #if DEBUG
        // `-probe <file>` (a path, on a device inside the app's own folder) runs Spike/probe.js in the page and writes what it measured
        if let f = UserDefaults.standard.string(forKey: "probe"), let js = try? String(contentsOf: URL(filePath: f, relativeTo: .homeDirectory), encoding: .utf8) {
            Task {
                try? await Task.sleep(for: .seconds(3))
                let r = try? await w.callAsyncJavaScript(js, contentWorld: .page) as? String
                try? r?.write(to: URL.temporaryDirectory.appending(path: "probe.json"), atomically: true, encoding: .utf8)
            }
        }
        #endif
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        // a cancelled load, or one that became a download, is not a failure
        let ns = e as NSError
        guard w === web, !(ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled), !(ns.domain == "WebKitErrorDomain" && ns.code == 102), case .open(let a) = phase else { return }
        closePage()
        phase = .failed([Failure(url: a.url, reason: e.localizedDescription)])
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        guard w === web else { return }
        if crashes.tooMany(at: .now) { closePage(); phase = .stopped } else { w.reload() }
    }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url else { return .cancel }
        if a.shouldPerformDownload, isOurs(u) || ["blob", "data"].contains(u.scheme) { return .download }
        // a new window: WebKit asks for one only after a tap, and `createWebViewWith` decides where it goes
        guard let frame = a.targetFrame else { return .allow }
        if isOurs(u) || u.scheme == "about" { return .allow }
        if !frame.isMainFrame { return ["blob", "data"].contains(u.scheme) ? .allow : .cancel }
        // Links to other boxes and a few buttons of the page lead away in the same window. A script can do that too, without a tap, so the person is asked before anything leaves the app.
        if question == nil { leave(to: u, tapped: false) }
        return .cancel
    }

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if r.isForMainFrame, (r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-SkyCtl-Relay") == "box-unreachable" { documentLost = true }
        let attached = (r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        return r.canShowMIMEType && !attached ? .allow : .download
    }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { if isOurs(u) { w.load(a.request) } else { leave(to: u, tapped: true) } }
        return nil
    }

    /// A link that leaves this box: another box is shown in this app, everything else in the browser. Nothing leaves the app without a tap or a yes.
    private func leave(to u: URL, tapped: Bool) {
        guard u.scheme == "https" || u.scheme == "http" else { return }
        if let box = store.box(at: u), box.id != boxID { openBox(box.id, BoxAddress.place(in: u)); return }
        // the page knows this box by its own address too: what is there is this page, on its own port when that is free again
        if case .open(let a) = phase, BoxAddress.parse(u.absoluteString)?.base == a.url { fragment = BoxAddress.place(in: u); connect(); return }
        // what listens on this device is another app, or a door of ours that is closed
        if u.host() == "127.0.0.1" { return }
        following?.cancel()
        following = Task {
            // a box nobody saved yet: one of these addresses, and it answers like one
            if let base = BoxAddress.parse(u.absoluteString)?.base, BoxAddress.kind(of: base) != .other, let hello = try? await HelloClient.probe(base), hello.box_id != boxID {
                guard !Task.isCancelled, question == nil, await ask(String(localized: "Open \(hello.name) in this app? It is added to your boxes."), cancels: true) else { return }
                store.remember(hello, at: base)
                openBox(hello.box_id, BoxAddress.place(in: u))
                return
            }
            guard !Task.isCancelled else { return }
            if !tapped { guard question == nil, await ask(String(localized: "Open \(u.host() ?? "") in your browser?"), cancels: true) else { return } }
            openOutside(u)
        }
    }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async { _ = await ask(m, cancels: false) }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async -> Bool { await ask(m, cancels: true) }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText: String?, initiatedByFrame f: WKFrameInfo) async -> String? {
        reply = String((defaultText ?? "").prefix(1000))
        return await ask(p, cancels: true, asksText: true) ? reply : nil
    }
    private func ask(_ text: String, cancels: Bool, asksText: Bool = false) async -> Bool {
        question?.answer(false)
        return await withCheckedContinuation { c in
            var open = true
            question = Question(text: text, cancels: cancels, asksText: asksText) { yes in if open { open = false; c.resume(returning: yes) } }
        }
    }

    /// iOS 27 lets the app answer the page's question for the location, so that it is asked in the box's name and not in the name of the relay's
    /// address, 127.0.0.1. An answer Yes still meets iOS's own question for the app. Before iOS 27 iOS asks for "127.0.0.1" by itself.
    @available(iOS 27.0, *)
    func webView(_ w: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo) async -> WKPermissionDecision {
        let name = store.box(boxID)?.name ?? "SkyCtl"
        return await ask(String(localized: "\(name) would like to use this device's location."), cancels: true) ? .grant : .deny
    }
}

extension BoxSession: WKDownloadDelegate {
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }

    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename: String) async -> URL? {
        if case .running = download { refused = String(localized: "One download at a time: wait for the other to end."); return nil }
        let name = (suggestedFilename as NSString).lastPathComponent
        let folder = Downloads.folder(id: boxID, name: store.box(boxID)?.name ?? "")
        guard (try? Downloads.prepare(folder)) != nil else { download = .failed(String(localized: "The folder for \(name) could not be made.")); return nil }
        let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        if r.expectedContentLength > free - 200_000_000 {
            download = .failed(String(localized: "Not enough space on this device for \(name) (\(r.expectedContentLength.formatted(.byteCount(style: .file))))."))
            return nil
        }
        download = .running(d, name)
        return Self.unused(name, in: folder)
    }

    /// WebKit refuses to write over a file: `a.fits`, `a 2.fits`, …
    nonisolated static func unused(_ name: String, in folder: URL) -> URL {
        let safe = name.isEmpty || name.hasPrefix(".") ? "download" + name : name
        let base = (safe as NSString).deletingPathExtension, ext = (safe as NSString).pathExtension
        var url = folder.appending(path: safe), n = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { url = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1 }
        return url
    }

    func downloadDidFinish(_ d: WKDownload) {
        if case .running(let mine, _) = download, mine === d, let u = d.progress.fileURL { download = .done(u) }
    }

    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        if let u = d.progress.fileURL { try? FileManager.default.removeItem(at: u) }
        if case .running(let mine, let name) = download, mine === d { download = .failed(String(localized: "\(name) was not downloaded: \(e.localizedDescription)")) }
    }
}

/// A box's downloads: in the app's Documents folder, where the Files app shows them (`UIFileSharingEnabled`), in a folder of its own
/// that iCloud does not back up (a night of FITS or SER files would fill the phone's backup) and that "Forget this box" removes.
enum Downloads {
    /// `skybox (e73a)`: the name as the person knows it, and a few characters of the box's id so that two boxes of one name stay apart.
    static func folder(id: String, name: String, in root: URL = .documentsDirectory) -> URL {
        var shown = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined().trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        if shown.isEmpty { shown = "SkyCtl" }
        return root.appending(path: "\(shown.prefix(40))\(tag(id))", directoryHint: .isDirectory)
    }

    private static func tag(_ id: String) -> String { " (\(id.drop { $0 == "b" || $0 == "_" }.prefix(4)))" }

    /// Makes the folder, marked as not to be backed up (the mark covers what is inside it).
    static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try folder.setResourceValues(v)
    }

    /// Removes the box's folder, also one made under a name the box had before it was renamed (the few characters of the id end its name).
    static func remove(id: String, name: String, in root: URL = .documentsDirectory) {
        let mine = folder(id: id, name: name, in: root)
        let tag = tag(id)
        for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where url.lastPathComponent.hasSuffix(tag) { try? FileManager.default.removeItem(at: url) }
        try? FileManager.default.removeItem(at: mine)
    }
}

/// The addresses a person said No to, by box: forgetting a box forgets them too, so a box added again is offered its addresses again.
enum Declined {
    private static let key = "declinedByBox"
    static func urls(of box: String, in d: UserDefaults = .standard) -> [String] { (d.dictionary(forKey: key) as? [String: [String]])?[box] ?? [] }
    static func add(_ url: URL, to box: String, in d: UserDefaults = .standard) {
        var all = (d.dictionary(forKey: key) as? [String: [String]]) ?? [:]
        all[box, default: []].append(url.absoluteString)
        d.set(all, forKey: key)
    }
    static func forget(box: String, in d: UserDefaults = .standard) {
        var all = (d.dictionary(forKey: key) as? [String: [String]]) ?? [:]
        all[box] = nil
        d.set(all, forKey: key)
    }
}
