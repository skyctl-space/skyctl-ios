import Foundation
import Network

struct NearbyBox: Identifiable, Equatable {
    let id: String
    let name: String
    /// nil until the host name is known
    var url: URL?
    /// The name did not resolve within its time (an announcer that is gone, or that does not answer): shown as such, and tried again on a tap.
    var unresolved = false
}

/// Finds the boxes that announce `_skyctl._tcp`. What a neighbour announces is a hint: the box is asked who it is before anything is saved.
@MainActor
final class BoxFinder: NSObject, ObservableObject, NetServiceDelegate {
    @Published var boxes: [NearbyBox] = []
    /// iOS refuses the local network to this app (Settings > Privacy > Local Network).
    @Published private(set) var denied = false
    private var browser: NWBrowser?
    private var resolving: [String: NetService] = [:]
    private var services: [String: (name: String, type: String, domain: String)] = [:]

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_skyctl._tcp", domain: nil), using: .tcp)
        b.stateUpdateHandler = { [weak self] state in MainActor.assumeIsolated { self?.changed(state) } }
        b.browseResultsChangedHandler = { [weak self] results, _ in MainActor.assumeIsolated { self?.take(results) } }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.cancel()
        browser = nil
        resolving.values.forEach { $0.stop() }
        resolving = [:]
        boxes = []
    }

    private func changed(_ state: NWBrowser.State) {
        switch state {
        case .ready: denied = false
        case .waiting(let e): if case .dns(let code) = e, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { denied = true }
        case .failed: stop(); DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
        default: break
        }
    }

    private func take(_ results: Set<NWBrowser.Result>) {
        var next: [NearbyBox] = []
        for r in results where next.count < 32 {
            guard case let .service(name, type, domain, _) = r.endpoint, case let .bonjour(txt) = r.metadata, let id = txt["id"],
                  id.range(of: "^[A-Za-z0-9_]{1,64}$", options: .regularExpression) != nil, !next.contains(where: { $0.id == id }) else { continue }
            let shown = Hello.clean(txt["name"] ?? name)
            let before = boxes.first { $0.id == id }
            next.append(NearbyBox(id: id, name: shown.isEmpty ? id : shown, url: before?.url, unresolved: before?.unresolved ?? false))
            services[id] = (name, type, domain)
            // one that did not resolve is asked again on a tap, not on every change of the list
            guard resolving[id]?.name != name, before?.unresolved != true else { continue }
            resolve(id)
        }
        resolving = resolving.filter { r in next.contains { $0.id == r.key } }
        services = services.filter { r in next.contains { $0.id == r.key } }
        boxes = next.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Six seconds, then `didNotResolve`: the row says so instead of turning for ever.
    private func resolve(_ id: String) {
        guard let (name, type, domain) = services[id] else { return }
        let s = NetService(domain: domain, type: type, name: name)
        s.delegate = self
        resolving[id] = s
        s.resolve(withTimeout: 6)
    }

    /// A tap on a box that did not resolve: ask again.
    func retry(_ id: String) {
        guard let i = boxes.firstIndex(where: { $0.id == id }), boxes[i].url == nil, boxes[i].unresolved else { return }
        boxes[i].unresolved = false
        resolve(id)
    }

    nonisolated func netServiceDidResolveAddress(_ s: NetService) {
        MainActor.assumeIsolated {
            // the name, not the IP: it survives a new DHCP lease, and the sign-in with it
            guard let id = resolving.first(where: { $0.value === s })?.key, let host = s.hostName, let i = boxes.firstIndex(where: { $0.id == id }) else { return }
            let url = BoxAddress.parse("http://\(host.trimmingCharacters(in: ["."])):\(s.port)")?.base
            boxes[i].url = url
            boxes[i].unresolved = url == nil
        }
    }

    nonisolated func netService(_ s: NetService, didNotResolve e: [String: NSNumber]) {
        MainActor.assumeIsolated {
            if let id = resolving.first(where: { $0.value === s })?.key { unresolved(id) }
            resolving = resolving.filter { $0.value !== s }
        }
    }

    /// The time for the name ran out: the row says "Not answering" (until a tap, or until the box is gone from the list).
    func unresolved(_ id: String) {
        if let i = boxes.firstIndex(where: { $0.id == id }), boxes[i].url == nil { boxes[i].unresolved = true }
    }
}
