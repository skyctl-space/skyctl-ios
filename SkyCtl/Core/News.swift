import Foundation

/// One item of the news file. Every field is plain text from the internet: it is shown as it is, never as HTML.
struct NewsItem: Codable, Identifiable, Hashable {
    let id: String
    let date: String
    let title: String
    let summary: String
    let url: URL

    /// The date in the person's own format; the file's text if it cannot be read.
    var shownDate: String {
        guard let d = try? Date(date + "T12:00:00Z", strategy: .iso8601) else { return date }
        return d.formatted(date: .abbreviated, time: .omitted)
    }
}

/// The opt-in news feed (ADR 0012): one static file on skyctl.app, asked for only when the person said yes.
enum NewsFeed {
    static let url = URL(string: "https://skyctl.app/news.json")!
    /// The hosts an item may link to; anything else is dropped.
    static let hosts: Set<String> = ["skyctl.app", "skyctl.space", "github.com"]
    static let maxItems = 20
    /// At most once a day, unless the person pulls the list down.
    static let interval: TimeInterval = 24 * 3600

    /// A plain GET: no cookies, no cache, no identifier; the User-Agent names only the app and its version.
    static func request(appVersion: String) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.httpMethod = "GET"
        r.httpShouldHandleCookies = false
        r.setValue("SkyCtl-iOS/\(appVersion)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// An ephemeral session with no cookie store and no cache: nothing is kept between requests.
    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }

    private struct File: Decodable {
        let version: Int
        let items: [Raw]
        struct Raw: Decodable {
            let id: String?, date: String?, title: String?, summary: String?, url: String?, min_app_version: String?
            /// An item that cannot be read is dropped, not the whole file.
            init(from d: Decoder) throws {
                let c = try? d.container(keyedBy: CodingKeys.self)
                func s(_ k: CodingKeys) -> String? { (try? c?.decodeIfPresent(String.self, forKey: k)) ?? nil }
                id = s(.id); date = s(.date); title = s(.title); summary = s(.summary); url = s(.url); min_app_version = s(.min_app_version)
            }
            enum CodingKeys: String, CodingKey { case id, date, title, summary, url, min_app_version }
        }
    }

    /// The items worth showing, or nil when the file is not a news file of a version this app reads.
    static func parse(_ data: Data, appVersion: String) -> [NewsItem]? {
        guard data.count <= 256 * 1024, let f = try? JSONDecoder().decode(File.self, from: data), f.version == 1 else { return nil }
        var seen = Set<String>()
        var out: [NewsItem] = []
        for r in f.items {
            guard let id = r.id, id.count <= 64, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }), seen.insert(id).inserted,
                  let date = r.date, date.count == 10, date.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil,
                  let title = r.title.map({ clean($0, 80) }), !title.isEmpty,
                  let u = r.url.flatMap(URL.init(string:)), u.scheme == "https", let host = u.host(), hosts.contains(host.lowercased()), u.user == nil
            else { continue }
            if let min = r.min_app_version, older(appVersion, than: min) { continue }
            out.append(NewsItem(id: id, date: date, title: title, summary: clean(r.summary ?? "", 280), url: u))
            if out.count == maxItems { break }
        }
        return out
    }

    /// One paragraph of plain text: no control characters, no line breaks, not too long.
    static func clean(_ s: String, _ max: Int) -> String {
        String(s.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(max))
    }

    /// "0.1.0" is older than "0.2.0"; a version that cannot be read is never older.
    static func older(_ a: String, than b: String) -> Bool {
        let n = { (s: String) in s.split(separator: "-")[0].split(separator: ".").map { Int($0) } }
        let x = n(a), y = n(b)
        guard x.count == 3, y.count == 3, !x.contains(nil), !y.contains(nil) else { return false }
        return x.map { $0! }.lexicographicallyPrecedes(y.map { $0! })
    }

    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
}

/// The person's answer, the last copy of the file, and when it was fetched. Nothing is fetched before the answer is yes.
@MainActor
final class NewsStore: ObservableObject {
    enum Choice: String { case unasked, on, off }

    @Published private(set) var choice: Choice
    @Published private(set) var items: [NewsItem] = []
    @Published private(set) var loading = false

    private let defaults: UserDefaults
    private let cache: URL
    private let fetch: (URLRequest) async throws -> (Data, URLResponse)

    init(defaults: UserDefaults = .standard, cache: URL? = nil, fetch: ((URLRequest) async throws -> (Data, URLResponse))? = nil) {
        self.defaults = defaults
        self.cache = cache ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "news.json")
        let session = NewsFeed.session()
        self.fetch = fetch ?? { try await session.data(for: $0) }
        choice = Choice(rawValue: defaults.string(forKey: "news.choice") ?? "") ?? .unasked
        #if DEBUG
        // for screenshots and tests from the command line, in a debug build only: a file given as if it were fetched
        if let path = defaults.string(forKey: "newsFile"), let d = FileManager.default.contents(atPath: path) { try? d.write(to: self.cache) }
        #endif
        if choice == .on, let d = try? Data(contentsOf: self.cache) { items = NewsFeed.parse(d, appVersion: NewsFeed.appVersion) ?? [] }
    }

    func set(_ on: Bool) {
        choice = on ? .on : .off
        defaults.set(choice.rawValue, forKey: "news.choice")
        if on { Task { await refresh(force: true) } } else {
            // off means off: the copy and the time of the last fetch go too
            items = []
            try? FileManager.default.removeItem(at: cache)
            defaults.removeObject(forKey: "news.fetched")
        }
    }

    /// At most once a day, or whenever `force` (a pull to refresh). Only ever when the person said yes.
    func refresh(force: Bool) async {
        guard choice == .on, !loading else { return }
        let last = defaults.object(forKey: "news.fetched") as? Date
        if !force, let last, Date().timeIntervalSince(last) < NewsFeed.interval, last <= Date() { return }
        loading = true
        defer { loading = false }
        // the attempt counts, answered or not: an app with no internet does not ask again at every start
        defaults.set(Date(), forKey: "news.fetched")
        guard let (data, response) = try? await fetch(NewsFeed.request(appVersion: NewsFeed.appVersion)),
              (response as? HTTPURLResponse)?.statusCode == 200, let parsed = NewsFeed.parse(data, appVersion: NewsFeed.appVersion), choice == .on
        else { return }
        items = parsed
        try? data.write(to: cache, options: .atomic)
    }
}
