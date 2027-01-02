import Foundation

/// Where a box can be reached. The order is the order of preference when several answer.
enum AddressKind: Int, Codable, Comparable {
    case secure, localName, localIP, tailscale, other
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .secure: String(localized: "Secure address")
        case .localName, .localIP: String(localized: "Local network")
        case .tailscale: String(localized: "Tailscale")
        case .other: String(localized: "Other address")
        }
    }
}

/// An address somebody typed, scanned or that a box told us about, checked before it is used.
struct BoxAddress: Equatable {
    /// `scheme://host[:port]/`, nothing else.
    let base: URL
    /// `pair=<id>.<secret>` of a scanned pairing code: used for one page load, never stored or logged.
    let pairing: String?
    /// The person gave no port: plain http is tried on 80 and on 8080.
    let portWasGiven: Bool

    var candidates: [URL] {
        guard base.scheme == "http", !portWasGiven, var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return [base] }
        c.port = 8080
        return [base] + [c.url].compactMap { $0 }
    }

    static func parse(_ text: String) -> BoxAddress? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count < 600 else { return nil }
        if !s.contains("://") {
            let host = s.prefix { !"/:#?".contains($0) }.lowercased()
            s = (host.hasSuffix(".ts.net") || host.hasSuffix(".skyctl.link") ? "https://" : "http://") + s
        }
        guard let c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), ["http", "https"].contains(scheme),
              c.user == nil, c.password == nil,
              let host = c.host?.lowercased().trimmingCharacters(in: ["."]), isHostName(host), !isThisDevice(host) else { return nil }
        // plain http only where the traffic stays on a private network; the relay's names are https only
        if scheme == "http", !isPrivate(host) || host.hasSuffix(".skyctl.link") { return nil }
        if let p = c.port, !(1...65535).contains(p) { return nil }
        var out = URLComponents()
        out.scheme = scheme
        out.host = host
        out.port = c.port == (scheme == "http" ? 80 : 443) ? nil : c.port
        out.path = "/"
        guard let base = out.url else { return nil }
        let pairing = c.percentEncodedFragment.flatMap { $0.range(of: "^pair=[A-Za-z0-9._~-]{8,200}$", options: .regularExpression) == nil ? nil : $0 }
        return BoxAddress(base: base, pairing: pairing, portWasGiven: c.port != nil)
    }

    static func kind(of url: URL) -> AddressKind {
        let host = url.host()?.lowercased() ?? ""
        if host.hasSuffix(".skyctl.link") { return .secure }
        if host.hasSuffix(".ts.net") { return .tailscale }
        if let ip = ipv4(host) { return isTailnet(ip) ? .tailscale : isPrivate(host) ? .localIP : .other }
        return isPrivate(host) ? .localName : .other
    }

    /// The place in SkyCtl's page that a link names (`/monitor`), for the same place in this app. Never a pairing code: that is for the person to scan.
    static func place(in url: URL) -> String? {
        guard let f = url.fragment(percentEncoded: true), f.count <= 300, !f.contains("pair="), f.range(of: "^[A-Za-z0-9/&=%._~-]+$", options: .regularExpression) != nil else { return nil }
        return f
    }

    private static func isHostName(_ h: String) -> Bool {
        !h.isEmpty && h.count <= 253 && h.range(of: "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$", options: .regularExpression) != nil
            && (ipv4(h) != nil || h.range(of: "^[0-9.]+$", options: .regularExpression) == nil)
    }

    /// A box is never the phone itself, and what listens there is another app.
    private static func isThisDevice(_ host: String) -> Bool { host == "localhost" || host.hasSuffix(".localhost") || ipv4(host)?[0] == 127 }

    static func isPrivate(_ host: String) -> Bool {
        if let ip = ipv4(host) {
            return ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168) || (ip[0] == 169 && ip[1] == 254) || isTailnet(ip)
        }
        return !host.contains(".") || [".local", ".lan", ".home.arpa", ".internal", ".ts.net"].contains { host.hasSuffix($0) }
    }

    private static func isTailnet(_ ip: [Int]) -> Bool { ip[0] == 100 && (64...127).contains(ip[1]) }

    private static func ipv4(_ h: String) -> [Int]? {
        let p = h.split(separator: ".", omittingEmptySubsequences: false)
        let n = p.compactMap { part in part.count <= 3 && (part == "0" || !part.hasPrefix("0")) ? Int(part) : nil }
        return p.count == 4 && n.count == 4 && n.allSatisfy { (0...255).contains($0) } ? n : nil
    }
}
