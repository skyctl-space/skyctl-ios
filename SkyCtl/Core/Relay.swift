import Foundation
import Network

/// A door on 127.0.0.1 to one box that speaks plain http.
///
/// Since iOS 27 WebKit runs a plain-http page without its fast JavaScript compiler, unless the page comes from this device (measured on the
/// iOS 27.2 simulator: 6 to 12 times slower). So the page is loaded from here, and the bytes go to the box as they are. The network leg is
/// what it was before: plain http.
final class Relay: @unchecked Sendable {
    let secret = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
    private let host: NWEndpoint.Host, port: NWEndpoint.Port, target: String
    private let queue = DispatchQueue(label: "skyctl.relay")
    private var listener: NWListener?
    private var pipes: [ObjectIdentifier: Pipe] = [:]
    /// Said (on the relay's queue, once per change) when the box stops answering and when it answers again.
    var onReach: (@Sendable (Bool) -> Void)?
    private var reachable: Bool?

    init?(to base: URL) {
        guard base.scheme == "http", let h = base.host(), let p = NWEndpoint.Port(rawValue: UInt16(base.port ?? 80)) else { return nil }
        (host, port) = (NWEndpoint.Host(h), p)
        target = base.port.map { "\(h):\($0)" } ?? h
    }

    static let unreachableBody = #"{"error":"The box is not answering"}"#

    /// Opens the door, on the port it had before when that is free; returns the port.
    func start(preferring preferred: UInt16?) async throws -> UInt16 {
        if let preferred {
            // a door closed a moment ago holds its port a little longer
            for _ in 0..<8 {
                if let got = try? await listen(on: preferred) { return got }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        return try await listen(on: 0)
    }

    private func listen(on wanted: UInt16) async throws -> UInt16 {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: wanted) ?? .any)
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        return try await withCheckedThrowingContinuation { done in
            let start = Start(done)
            l.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard let p = l.port?.rawValue else { return }
                    self?.listener = l
                    start.end(.success(p))
                case .waiting(let e), .failed(let e):
                    l.cancel()
                    if self?.listener === l { self?.listener = nil }
                    start.end(.failure(e))
                default: break
                }
            }
            l.start(queue: queue)
        }
    }

    /// The port of the open door.
    var doorPort: UInt16? { queue.sync { listener?.port?.rawValue } }

    /// Does the door take a connection? (`isOpen` is what the listener says; after the background it can be out of date.)
    func answers() async -> Bool {
        guard let p = doorPort, let port = NWEndpoint.Port(rawValue: p) else { return false }
        let c = NWConnection(host: .ipv4(.loopback), port: port, using: .tcp)
        return await withCheckedContinuation { k in
            let once = Once(k)
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: once.end(true); c.cancel()
                case .failed, .waiting, .cancelled: once.end(false); c.cancel()
                default: break
                }
            }
            c.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1.5) { once.end(false); c.cancel() }
        }
    }

    /// iOS closes the door while the app is in the background.
    var isOpen: Bool { queue.sync { listener?.state == .ready } }

    func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            pipes.values.forEach { $0.close() }
        }
    }

    private func accept(_ client: NWConnection) {
        guard let local = listener?.port?.rawValue else { client.cancel(); return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 8
        let box = NWConnection(host: host, port: port, using: NWParameters(tls: nil, tcp: tcp))
        let pipe = Pipe(client: client, box: box, rewriter: RequestRewriter(local: "127.0.0.1:\(local)", target: target, secret: secret)) { [weak self] up in
            guard let self, reachable != up else { return }
            reachable = up
            onReach?(up)
        }
        let id = ObjectIdentifier(pipe)
        pipes[id] = pipe
        pipe.start(on: queue) { [weak self] in self?.pipes[id] = nil }
    }
}

/// The answer to `answers`, given once. Only touched on the relay's queue.
private final class Once: @unchecked Sendable {
    private var done: CheckedContinuation<Bool, Never>?
    init(_ done: CheckedContinuation<Bool, Never>) { self.done = done }
    func end(_ v: Bool) { done?.resume(returning: v); done = nil }
}

/// The answer to `start`, given once. Only touched on the relay's queue.
private final class Start: @unchecked Sendable {
    private var done: CheckedContinuation<UInt16, Error>?
    init(_ done: CheckedContinuation<UInt16, Error>) { self.done = done }
    func end(_ r: Result<UInt16, Error>) { done?.resume(with: r); done = nil }
}

/// One connection of the web view and its connection to the box. Everything runs on the relay's queue; each side reads on only when the other
/// has taken what was read, so a large download never piles up in memory.
private final class Pipe {
    private let client: NWConnection, box: NWConnection
    private var rewriter: RequestRewriter
    private var closed = false
    /// The box has begun to answer: an error can no longer be said, only the end.
    private var answered = false
    private var ending = false
    /// The first bytes of the answer to an upgrade.
    private var start = Data()
    private var onClose: () -> Void = {}
    private let reach: (Bool) -> Void

    init(client: NWConnection, box: NWConnection, rewriter: RequestRewriter, reach: @escaping (Bool) -> Void) { (self.client, self.box, self.rewriter, self.reach) = (client, box, rewriter, reach) }

    func start(on queue: DispatchQueue, onClose: @escaping () -> Void) {
        self.onClose = onClose
        client.stateUpdateHandler = { [weak self] s in if case .failed = s { self?.close() } }
        box.stateUpdateHandler = { [weak self] s in
            switch s {
            // `waiting` is "no route yet": the page has its own way to say so and to try again
            case .failed, .waiting: self?.boxLost()
            default: break
            }
        }
        client.start(queue: queue)
        fromClient(boxStarted: false, queue)
    }

    private func fromClient(boxStarted: Bool, _ queue: DispatchQueue) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, complete, error in
            guard !closed else { return }
            var started = boxStarted
            if let data, !data.isEmpty {
                let out: Data
                do { out = try rewriter.feed(data) } catch { answer(error as? RequestRewriter.Failure == .forbidden ? "403 Forbidden" : "400 Bad Request"); return }
                // the box hears nothing before a request was let through
                if !started, !out.isEmpty { started = true; box.start(queue: queue); fromBox() }
                if !out.isEmpty {
                    box.send(content: out, completion: .contentProcessed { [self] e in
                        if e != nil { boxLost() } else if complete { close() } else { fromClient(boxStarted: started, queue) }
                    })
                    return
                }
            }
            if complete || error != nil { close() } else { fromClient(boxStarted: started, queue) }
        }
    }

    private func fromBox() {
        box.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, complete, error in
            guard !closed else { return }
            let last = complete || error != nil
            guard let data, !data.isEmpty else { if error != nil { boxLost() } else if last { finish() } else { fromBox() }; return }
            if !answered { reach(true) }
            answered = true
            if rewriter.waiting, !judge(data) { close(); return }
            client.send(content: data, completion: .contentProcessed { [self] e in
                if e != nil { close() } else if last { finish() } else { fromBox() }
            })
        }
    }

    /// Tells the rewriter whether the box took the upgrade. False: what the page sent after it is not let through.
    private func judge(_ data: Data) -> Bool {
        let yes = Data("HTTP/1.1 101".utf8)
        start.append(data.prefix(yes.count - start.count))
        guard start.count == yes.count else { return true }
        defer { start = Data() }
        guard let held = try? rewriter.answered(upgraded: start == yes) else { return false }
        if !held.isEmpty { box.send(content: held, completion: .contentProcessed { [self] e in if e != nil { boxLost() } }) }
        return true
    }

    private func answer(_ status: String, body: String = "", headers: String = "") {
        guard !closed, !ending else { return }
        ending = true
        let type = body.isEmpty ? "" : "Content-Type: application/json\r\n"
        client.send(content: Data("HTTP/1.1 \(status)\r\n\(type)\(headers)Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), completion: .contentProcessed { [self] _ in finish() })
    }

    /// The box went away: said when it had not begun to answer, else the answer just ends.
    /// It stays a 502, never a 503: the page reads a 503 of a sign-in as "the box is locked". The page shows the `error` of the body
    /// instead of the status text, and the header is for the app, which shows its own banner (`Relay.onReach`).
    private func boxLost() {
        if answered { if !ending { close() }; return }
        reach(false)
        answer("502 Bad Gateway", body: Relay.unreachableBody, headers: "X-SkyCtl-Relay: box-unreachable\r\nCache-Control: no-store\r\n")
    }

    /// Ends the web view's side after what was sent has arrived.
    private func finish() {
        guard !closed else { return }
        ending = true
        client.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [self] _ in close() })
    }

    func close() {
        guard !closed else { return }
        closed = true
        client.cancel()
        box.cancel()
        onClose()
    }
}
