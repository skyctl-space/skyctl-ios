import SwiftUI
import WebKit

struct BoxPage: View {
    let url: URL
    @StateObject private var model = PageModel()
    var body: some View {
        WebView(model: model, url: url)
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Measure") { Task { await model.measure() } } }
            .alert("Result", isPresented: Binding(get: { model.result != nil }, set: { if !$0 { model.result = nil } })) {
                Button("Copy") { UIPasteboard.general.string = model.result }
                Button("OK", role: .cancel) {}
            } message: { Text(model.result ?? "") }
    }
}

@MainActor
final class PageModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var result: String?
    let web: WKWebView
    private var home: URL?

    override init() {
        web = WKWebView(frame: .zero)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isInspectable = true
    }

    func load(_ url: URL) { if home == nil { home = url; web.load(URLRequest(url: url)) } }

    func measure() async {
        do {
            let js = try String(contentsOf: Bundle.main.url(forResource: "probe", withExtension: "js")!, encoding: .utf8)
            let v = try await web.callAsyncJavaScript(js, contentWorld: .page)
            result = v as? String ?? "no result"
        } catch { result = "failed: \(error.localizedDescription)" }
        // simctl reads this file back; the log cuts long lines
        try? result?.write(to: URL.documentsDirectory.appending(path: "result.json"), atomically: true, encoding: .utf8)
        NSLog("SPIKE result %@", result ?? "-")
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        NSLog("SPIKE loaded %@", w.url?.absoluteString ?? "-")
        if UserDefaults.standard.bool(forKey: "measure") { Task { try? await Task.sleep(for: .seconds(4)); await measure() } }
    }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        NSLog("SPIKE failed %@", e.localizedDescription); result = e.localizedDescription
    }

    private func outside(_ u: URL) -> Bool { u.host != home?.host || u.port != home?.port }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        if a.shouldPerformDownload { return .download }
        guard let u = a.request.url, a.targetFrame?.isMainFrame == true, ["http", "https"].contains(u.scheme), outside(u) else { return .allow }
        await UIApplication.shared.open(u)
        return .cancel
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy { r.canShowMIMEType ? .allow : .download }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { if outside(u) { UIApplication.shared.open(u) } else { w.load(a.request) } }
        return nil
    }
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename n: String) async -> URL? {
        URL.documentsDirectory.appending(path: "\(Int(Date().timeIntervalSince1970))-\((n as NSString).lastPathComponent)")
    }
    func downloadDidFinish(_ d: WKDownload) { NSLog("SPIKE download finished"); result = "Download saved in Files" }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) { result = "Download failed: \(e.localizedDescription)" }
}

struct WebView: UIViewRepresentable {
    let model: PageModel, url: URL
    func makeUIView(context: Context) -> WKWebView { model.load(url); return model.web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
