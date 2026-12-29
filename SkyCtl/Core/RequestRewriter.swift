import Foundation

/// The browser's side of the relay's connections: checks each request and puts the box's address in place of the relay's.
///
/// - Only our own web view gets through: it holds a cookie with a random secret. Without it another app on the phone could use the relay to
///   reach the box with this phone's Tailscale identity.
/// - `Host` and the page's own `Origin` become the box's, so the box's same-origin rules, and the addresses it writes into QR codes, are right.
///   Any other `Origin` is left as it is, for the box to refuse.
struct RequestRewriter {
    enum Failure: Error { case forbidden, malformed }

    static let cookie = "skyctl_app_relay"
    private static let end = Data("\r\n\r\n".utf8)
    private static let maxHead = 65_536

    let local: String
    let target: String
    let secret: String
    private var buffer = Data()
    private var bodyLeft = 0
    private var raw = false
    /// An upgrade was asked for: nothing more goes to the box until its answer is known (`answered`).
    private(set) var waiting = false

    init(local: String, target: String, secret: String) { (self.local, self.target, self.secret) = (local, target, secret) }

    mutating func feed(_ data: Data) throws -> Data {
        if raw { return data }
        buffer.append(data)
        if waiting {
            if buffer.count > Self.maxHead { throw Failure.malformed }
            return Data()
        }
        var out = Data()
        while !buffer.isEmpty, !waiting {
            if bodyLeft > 0 {
                let n = min(bodyLeft, buffer.count)
                out.append(buffer.prefix(n))
                buffer = Data(buffer.dropFirst(n))
                bodyLeft -= n
                continue
            }
            guard let r = buffer.range(of: Self.end) else {
                if buffer.count > Self.maxHead { throw Failure.malformed }
                break
            }
            guard r.lowerBound <= Self.maxHead, let head = String(data: buffer[..<r.lowerBound], encoding: .utf8) else { throw Failure.malformed }
            buffer = Data(buffer[r.upperBound...])
            out.append(try rewrite(head))
        }
        return out
    }

    /// The box's answer to the upgrade. Only after a yes do the bytes pass as they are; after a no the next request is checked like any other. Returns what was held back.
    mutating func answered(upgraded: Bool) throws -> Data {
        waiting = false
        raw = upgraded
        if !raw { return try feed(Data()) }
        defer { buffer = Data() }
        return buffer
    }

    private mutating func rewrite(_ head: String) throws -> Data {
        var lines = head.components(separatedBy: "\r\n")
        let request = lines.removeFirst()
        // origin-form only (`GET /path HTTP/1.1`): this is not a proxy to anywhere else
        guard request.range(of: "^[A-Z]+ /[^ ]* HTTP/1\\.1$", options: .regularExpression) != nil else { throw Failure.malformed }
        var out = [request, "Host: \(target)"], hosts: [String] = [], lengths: [String] = [], allowed = false, upgrade = false
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), line.unicodeScalars.allSatisfy({ $0.value >= 32 || $0 == "\t" }) else { throw Failure.malformed }
            let name = line[..<colon].lowercased()
            guard name.range(of: "^[!#$%&'*+.^_`|~0-9a-z-]+$", options: .regularExpression) != nil else { throw Failure.malformed }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch name {
            case "host": hosts.append(value.lowercased())
            case "transfer-encoding": throw Failure.malformed // the web view always says how long a body is
            case "content-length": lengths.append(value); out.append(line)
            case "origin": out.append(value == "http://\(local)" ? "Origin: http://\(target)" : line)
            case "referer": break
            case "cookie":
                let all = value.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                if all.contains("\(Self.cookie)=\(secret)") { allowed = true }
                let rest = all.filter { !$0.hasPrefix("\(Self.cookie)=") && !$0.isEmpty }
                if !rest.isEmpty { out.append("Cookie: " + rest.joined(separator: "; ")) }
            case "upgrade": upgrade = value.lowercased() == "websocket"; out.append(line)
            default: out.append(line)
            }
        }
        guard hosts == [local], allowed else { throw Failure.forbidden }
        if let l = lengths.first {
            guard lengths.count == 1, l.range(of: "^[0-9]{1,15}$", options: .regularExpression) != nil, let n = Int(l) else { throw Failure.malformed }
            bodyLeft = n
        }
        if upgrade {
            guard bodyLeft == 0 else { throw Failure.malformed }
            waiting = true
        }
        return Data((out.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
}
