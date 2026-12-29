import Network
import XCTest
@testable import SkyCtl

final class AddressTests: XCTestCase {
    func testWhatPeopleType() {
        let cases: [(String, String)] = [
            ("mybox.local", "http://mybox.local/"), (" http://MyBox.local:8080/x?y#z ", "http://mybox.local:8080/"), ("192.168.1.20:8080", "http://192.168.1.20:8080/"),
            ("box.tail1234.ts.net", "https://box.tail1234.ts.net/"), ("https://ab12.skyctl.link:8443", "https://ab12.skyctl.link:8443/"), ("http://10.42.0.1:80", "http://10.42.0.1/"), ("skyctl", "http://skyctl/"),
        ]
        for (text, want) in cases { XCTAssertEqual(BoxAddress.parse(text)?.base.absoluteString, want, text) }
    }

    func testWhatIsRefused() {
        for text in ["", "http://", "http://example.com", "http://8.8.8.8", "http://100.128.0.1", "http://ab.skyctl.link", "ftp://a.local", "javascript:alert(1)", "http://user:pw@a.local", "http://a.local:99999", "http://[::1]/", "http://1.2.3", "http://010.0.0.1", "http://a b.local"] {
            XCTAssertNil(BoxAddress.parse(text), text)
        }
    }

    func testPairingCodeIsTakenAndNothingElse() {
        XCTAssertEqual(BoxAddress.parse("http://a.local:8080/#pair=p1.AbC_123-x")?.pairing, "pair=p1.AbC_123-x")
        XCTAssertNil(BoxAddress.parse("http://a.local/#site=1,2")?.pairing)
        XCTAssertNil(BoxAddress.parse("http://a.local/#pair=a.b%22><script>12345")?.pairing)
    }

    func testCandidatesAndKinds() {
        XCTAssertEqual(BoxAddress.parse("a.local")?.candidates.map(\.absoluteString), ["http://a.local/", "http://a.local:8080/"])
        XCTAssertEqual(BoxAddress.parse("a.local:8081")?.candidates.count, 1)
        let kinds: [(String, AddressKind)] = [("https://a.skyctl.link/", .secure), ("http://a.local/", .localName), ("http://10.0.0.2/", .localIP), ("http://100.100.1.1/", .tailscale), ("https://a.b.ts.net/", .tailscale), ("https://example.com/", .other)]
        for (u, k) in kinds { XCTAssertEqual(BoxAddress.kind(of: URL(string: u)!), k, u) }
    }
}

final class ConnectorTests: XCTestCase {
    private let ip = URL(string: "http://10.0.0.2/")!, near = URL(string: "http://a.local/")!, tail = URL(string: "https://a.b.ts.net/")!
    private func hello(_ id: String = "b_1") -> Hello { Hello(box_id: id, name: "A", version: nil) }

    func testBestAddressWinsEvenWhenALittleSlower() async {
        let (near, h) = (near, hello())
        let r = await Connector.connect([tail, near], expecting: "b_1", grace: .seconds(5)) { u in if u == near { try await Task.sleep(for: .milliseconds(80)) }; return h }
        XCTAssertEqual(r.found?.url, near)
    }

    func testASilentBetterAddressDoesNotHoldEverythingUp() async {
        let (near, h) = (near, hello()), start = ContinuousClock.now
        let r = await Connector.connect([tail, near], expecting: "b_1", grace: .milliseconds(100)) { u in if u == near { try await Task.sleep(for: .seconds(20)) }; return h }
        XCTAssertEqual(r.found?.url, tail)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }

    func testAnotherBoxAtTheAddressIsNotTaken() async {
        let (ip, h, other) = (ip, hello(), hello("b_2"))
        let r = await Connector.connect([ip, tail], expecting: "b_1") { $0 == ip ? other : h }
        XCTAssertEqual(r.found?.url, tail)
        XCTAssertEqual(r.failures.map(\.url), [ip])
    }

    func testNobodyAnswers() async {
        let r = await Connector.connect([ip, tail], expecting: "b_1") { _ in throw URLError(.timedOut) }
        XCTAssertNil(r.found)
        XCTAssertEqual(r.failures.count, 2)
    }
}

@MainActor
final class StoreTests: XCTestCase {
    func testRemembersAcrossStartsAndKeepsStorageApart() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "boxes.json")
        let s = BoxStore(file: file), h = Hello(box_id: "b_1", name: "A", version: nil)
        let a = s.remember(h, at: URL(string: "http://a.local/")!), b = s.remember(h, at: URL(string: "https://a.b.ts.net/")!)
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual(s.remember(h, at: a.url).id, a.id)
        s.setRelayPort(50123, box: "b_1", address: a.id)
        let again = BoxStore(file: file)
        XCTAssertEqual(again.boxes, s.boxes)
        XCTAssertEqual(again.box("b_1")?.addresses.first?.relayPort, 50123)
        XCTAssertEqual(again.forget(address: a.id, of: "b_1"), [a.id])
        XCTAssertEqual(again.forget(address: b.id, of: "b_1"), [], "the last address stays")
        XCTAssertEqual(again.forget("b_1"), [b.id])
    }

    func testADamagedFileIsKeptAside() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: dir.appending(path: "boxes.json"))
        let s = BoxStore(file: dir.appending(path: "boxes.json"))
        XCTAssertNotNil(s.problem)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path()).filter { $0.contains("damaged") }.count, 1)
    }

    func testDownloadsNeverOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appending(path: "a.fits"))
        XCTAssertEqual(BoxSession.unused("a.fits", in: dir).lastPathComponent, "a 2.fits")
        XCTAssertEqual(BoxSession.unused(".hidden", in: dir).lastPathComponent, "download.hidden")
    }
}

final class RewriterTests: XCTestCase {
    private func make() -> RequestRewriter { RequestRewriter(local: "127.0.0.1:5000", target: "a.local:8080", secret: "s3") }
    private let ok = "Host: 127.0.0.1:5000\r\nCookie: x=1; skyctl_app_relay=s3; skyctl_session=abc\r\n"

    func testHostOriginAndCookie() throws {
        var r = make()
        let out = String(decoding: try r.feed(Data("POST /api/x HTTP/1.1\r\n\(ok)Origin: http://127.0.0.1:5000\r\nReferer: http://127.0.0.1:5000/\r\nContent-Length: 2\r\n\r\nhi".utf8)), as: UTF8.self)
        XCTAssertEqual(out, "POST /api/x HTTP/1.1\r\nHost: a.local:8080\r\nCookie: x=1; skyctl_session=abc\r\nOrigin: http://a.local:8080\r\nContent-Length: 2\r\n\r\nhi")
    }

    func testAnotherOriginIsNotMadeOurs() throws {
        var r = make()
        XCTAssertTrue(String(decoding: try r.feed(Data("GET / HTTP/1.1\r\n\(ok)Origin: http://evil.example\r\n\r\n".utf8)), as: UTF8.self).contains("Origin: http://evil.example"))
    }

    func testAnySplitOfTwoRequestsGivesTheSame() throws {
        let two = Data("PUT /a HTTP/1.1\r\n\(ok)Content-Length: 6\r\n\r\n\r\n\r\nabGET /b HTTP/1.1\r\n\(ok)\r\n".utf8)
        var whole = make()
        let want = try whole.feed(two)
        for cut in 1..<two.count { var r = make(); XCTAssertEqual(try r.feed(two.prefix(cut)) + r.feed(two.suffix(from: cut)), want, "cut at \(cut)") }
        var slow = make()
        XCTAssertEqual(try two.reduce(into: Data()) { $0 += try slow.feed(Data([$1])) }, want)
    }

    func testWebSocketGoesThroughRaw() throws {
        var r = make()
        let frame = Data([0x81, 0x85, 0, 13, 10, 13, 10, 13, 10])
        let out = try r.feed(Data("GET /api/ws HTTP/1.1\r\n\(ok)Connection: Upgrade\r\nUpgrade: websocket\r\n\r\n".utf8) + frame)
        XCTAssertTrue(out.suffix(frame.count) == frame)
        XCTAssertEqual(try r.feed(frame), frame)
    }

    func testWhatIsRefused() {
        let forbidden = ["GET / HTTP/1.1\r\nHost: 127.0.0.1:5000\r\n\r\n", "GET / HTTP/1.1\r\nHost: 127.0.0.1:5000\r\nCookie: skyctl_app_relay=s4\r\n\r\n", "GET / HTTP/1.1\r\nHost: evil.example\r\nCookie: skyctl_app_relay=s3\r\n\r\n", "GET / HTTP/1.1\r\n\(ok)Host: b\r\n\r\n"]
        let malformed = ["GET http://other/ HTTP/1.1\r\n\(ok)\r\n", "CONNECT other:443 HTTP/1.1\r\n\(ok)\r\n", "POST / HTTP/1.1\r\n\(ok)Transfer-Encoding: chunked\r\n\r\n", "POST / HTTP/1.1\r\n\(ok)Content-Length: 1\r\nContent-Length: 2\r\n\r\n", "POST / HTTP/1.1\r\n\(ok)Content-Length: +5\r\n\r\n", "GET / HTTP/1.1\r\n\(ok) folded: x\r\n\r\n", "GET / HTTP/1.1\r\n\(ok)A: b\nC: d\r\n\r\n", "GET / HTTP/1.1\r\n\(ok)Host : b\r\n\r\n"]
        for (texts, want) in [(forbidden, RequestRewriter.Failure.forbidden), (malformed, .malformed)] {
            for t in texts { var r = make(); XCTAssertThrowsError(try r.feed(Data(t.utf8)), t) { XCTAssertEqual($0 as? RequestRewriter.Failure, want, t) } }
        }
        var r = make()
        XCTAssertThrowsError(try r.feed(Data(repeating: 65, count: 70_000)))
    }
}

/// The relay in front of a small real server on this device.
final class RelayTests: XCTestCase {
    private var server: NWListener!
    private let big = Data((0..<5_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    private let heard = Heard()

    override func setUp() async throws {
        server = try NWListener(using: .tcp, on: .any)
        let (big, heard) = (big, heard)
        server.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { d, _, _, _ in
                heard.add(String(decoding: d ?? Data(), as: UTF8.self))
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: \(big.count)\r\nConnection: close\r\n\r\n".utf8) + big, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
        }
        let ready = expectation(description: "server")
        server.stateUpdateHandler = { if $0 == .ready { ready.fulfill() } }
        server.start(queue: .global())
        await fulfillment(of: [ready], timeout: 5)
    }
    override func tearDown() { server.cancel() }

    private func get(_ port: UInt16, cookie: String?) async throws -> (Data, Int) {
        var rq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/x")!)
        rq.httpShouldHandleCookies = false
        if let cookie { rq.setValue("\(RequestRewriter.cookie)=\(cookie)", forHTTPHeaderField: "Cookie") }
        let (d, r) = try await URLSession(configuration: .ephemeral).data(for: rq)
        return (d, (r as! HTTPURLResponse).statusCode)
    }

    func testOnlyWithTheSecretAndEveryByteArrives() async throws {
        let to = Int(server.port!.rawValue), relay = Relay(to: URL(string: "http://127.0.0.1:\(to)/")!)!
        let port = try await relay.start(preferring: nil)
        let (none, refused) = try await get(port, cookie: nil)
        XCTAssertEqual(refused, 403); XCTAssertTrue(none.isEmpty); XCTAssertEqual(heard.all, [], "the box must not hear of it")
        let (data, code) = try await get(port, cookie: relay.secret)
        XCTAssertEqual(code, 200); XCTAssertEqual(data, big)
        XCTAssertTrue(heard.all[0].contains("Host: 127.0.0.1:\(to)\r\n")); XCTAssertFalse(heard.all[0].contains(relay.secret))
        relay.stop()
        XCTAssertFalse(relay.isOpen)
        let again = try await relay.start(preferring: port)
        XCTAssertEqual(again, port, "the page's origin stays the same")
        relay.stop()
    }

    func testABoxThatIsGoneIsSaid() async throws {
        let relay = Relay(to: URL(string: "http://127.0.0.1:1/")!)!
        let port = try await relay.start(preferring: nil)
        let (_, code) = try await get(port, cookie: relay.secret)
        XCTAssertEqual(code, 502)
        relay.stop()
    }
}

final class Heard: @unchecked Sendable {
    private let lock = NSLock(); private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}
