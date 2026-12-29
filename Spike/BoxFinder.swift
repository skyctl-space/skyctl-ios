import Foundation
import Network

struct FoundBox: Identifiable {
    var id: String { boxID }
    let boxID: String, name: String, version: String
    var url: URL?
}

/// Browses `_skyctl._tcp`. The host name (not the IP) is resolved, because a stable name keeps the web view's sign-in.
final class BoxFinder: NSObject, ObservableObject, NetServiceDelegate {
    @Published var boxes: [FoundBox] = []
    @Published var state = "starting"
    private var browser: NWBrowser?
    private var resolving: [String: NetService] = [:]

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_skyctl._tcp", domain: nil), using: .tcp)
        b.stateUpdateHandler = { [weak self] s in self?.state = "\(s)"; NSLog("SPIKE browser %@", "\(s)") }
        b.browseResultsChangedHandler = { [weak self] results, _ in self?.take(results) }
        b.start(queue: .main)
        browser = b
    }

    private func take(_ results: Set<NWBrowser.Result>) {
        let old = Dictionary(boxes.map { ($0.boxID, $0.url) }, uniquingKeysWith: { a, _ in a })
        var next: [FoundBox] = []
        var live = Set<String>()
        for r in results {
            guard case let .service(name, type, domain, _) = r.endpoint, case let .bonjour(txt) = r.metadata,
                  let id = txt["id"], !next.contains(where: { $0.boxID == id }) else { continue }
            live.insert(id)
            next.append(FoundBox(boxID: id, name: txt["name"] ?? name, version: txt["ver"] ?? "?", url: old[id] ?? nil))
            if resolving[id]?.name != name {
                let s = NetService(domain: domain, type: type, name: name)
                s.delegate = self
                resolving[id] = s
                s.resolve(withTimeout: 5)
            }
        }
        resolving = resolving.filter { live.contains($0.key) }
        boxes = next.sorted { $0.name < $1.name }
    }

    func netServiceDidResolveAddress(_ s: NetService) {
        guard let id = resolving.first(where: { $0.value === s })?.key, var host = s.hostName else { return }
        if host.hasSuffix(".") { host.removeLast() }
        let url = URL(string: s.port == 80 ? "http://\(host)/" : "http://\(host):\(s.port)/")
        if let i = boxes.firstIndex(where: { $0.boxID == id }) { boxes[i].url = url }
        NSLog("SPIKE found %@ %@", id, url?.absoluteString ?? "-")
    }

    func netService(_ s: NetService, didNotResolve e: [String: NSNumber]) { NSLog("SPIKE unresolved %@ %@", s.name, "\(e)") }
}
