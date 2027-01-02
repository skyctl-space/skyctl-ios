import Network
import WebKit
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
        for text in ["", "http://", "http://example.com", "http://8.8.8.8", "http://100.128.0.1", "http://ab.skyctl.link", "ftp://a.local", "javascript:alert(1)", "http://user:pw@a.local", "http://a.local:99999", "http://[::1]/", "http://1.2.3", "http://010.0.0.1", "http://a b.local", "127.0.0.1", "http://127.1.2.3:8080", "localhost:8080", "http://a.localhost"] {
            XCTAssertNil(BoxAddress.parse(text), text)
        }
    }

    /// What the app takes, iOS must let through: Info.plist lists the names and ranges that plain http may go to.
    func testIOSLetsPlainHttpThroughWhereTheAppDoes() async {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1
        let session = URLSession(configuration: c)
        for host in ["test-x.local", "testx", "test-x.lan", "test-x.home.arpa", "test-x.internal", "192.168.254.254", "10.254.254.254", "172.31.254.254", "169.254.254.254", "100.64.0.1", "100.127.255.254"] {
            XCTAssertNotNil(BoxAddress.parse(host), host)
            do { _ = try await session.data(from: URL(string: "http://\(host)/")!) } catch { XCTAssertNotEqual((error as? URLError)?.code, .appTransportSecurityRequiresSecureConnection, host) }
        }
        do { _ = try await session.data(from: URL(string: "http://test-x.example/")!); XCTFail("plain http to a public name") } catch { XCTAssertEqual((error as? URLError)?.code, .appTransportSecurityRequiresSecureConnection) }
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

final class PlaceTests: XCTestCase {
    func testALinkNamesAPlaceButNeverAPairingCode() {
        func place(_ f: String) -> String? { BoxAddress.place(in: URL(string: "http://skybox.local/" + f)!) }
        XCTAssertEqual(place("#fleet"), "fleet")
        XCTAssertEqual(place("#settings/security"), "settings/security")
        XCTAssertEqual(place("#/monitor&home=http%3A%2F%2F127.0.0.1%3A20001"), "/monitor&home=http%3A%2F%2F127.0.0.1%3A20001")
        XCTAssertNil(place("")); XCTAssertNil(place("#pair=abcdefgh.secret")); XCTAssertNil(place("#" + String(repeating: "a", count: 400)))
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

    private func store(_ json: String) throws -> (BoxStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: dir.appending(path: "boxes.json"))
        return (BoxStore(file: dir.appending(path: "boxes.json")), dir)
    }

    func testTheBareListOfTheFirstBuildsIsRead() throws {
        let id = UUID()
        let (s, _) = try store(#"[{"id":"b_1","name":"A","addresses":[{"id":"\#(id)","url":"http://a.local/","relayPort":50123}]}]"#)
        XCTAssertNil(s.problem); XCTAssertTrue(s.readWhole)
        XCTAssertEqual(s.box("b_1")?.addresses, [SavedAddress(id: id, url: URL(string: "http://a.local/")!, relayPort: 50123)])
    }

    func testOneUnreadableBoxDoesNotTakeTheOthers() throws {
        let (s, dir) = try store(#"{"version":2,"new":1,"boxes":[{"id":"b_1"},{"id":"b_2","name":"B","addresses":[{"url":"http://b.local/"}]}]}"#)
        XCTAssertEqual(s.boxes.map(\.id), ["b_2"])
        XCTAssertNotNil(s.problem); XCTAssertFalse(s.readWhole)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path()).filter { $0.contains("damaged") }.count, 1)
        XCTAssertEqual(BoxStore(file: dir.appending(path: "boxes.json")).boxes, s.boxes)
    }

    func testNamesAreOneVisibleLine() {
        XCTAssertEqual(Hello.clean(" A\u{202E}B\u{7}\nC\u{2028}D "), "ABCD")
        XCTAssertEqual(Hello.clean(String(repeating: "x", count: 500)).count, 60)
    }

    func testTheThirdCrashInAMinuteIsOneTooMany() {
        var c = CrashCount(); let t = Date()
        XCTAssertEqual([0, 10, 80, 90, 100].map { c.tooMany(at: t + $0) }, [false, false, false, false, true])
    }

    func testDownloadsNeverOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appending(path: "a.fits"))
        XCTAssertEqual(BoxSession.unused("a.fits", in: dir).lastPathComponent, "a 2.fits")
        XCTAssertEqual(BoxSession.unused(".hidden", in: dir).lastPathComponent, "download.hidden")
    }
}

final class KeepingTests: XCTestCase {
    func testADownloadFolderIsPerBoxOutOfTheBackupAndGoneWithTheBox() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let a = Downloads.folder(id: "b_e73acdca20bf", name: "skybox", in: root), b = Downloads.folder(id: "b_ffee11223344", name: "skybox", in: root)
        XCTAssertEqual(a.lastPathComponent, "skybox (e73a)")
        XCTAssertNotEqual(a, b, "two boxes of one name stay apart")
        XCTAssertEqual(Downloads.folder(id: "b_1234", name: "../../x:y", in: root).deletingLastPathComponent().standardizedFileURL, root.standardizedFileURL, "a name cannot leave the folder")
        try Downloads.prepare(a); try Downloads.prepare(b)
        XCTAssertEqual(try a.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        try Data("x".utf8).write(to: a.appending(path: "f.fits"))
        // the box was renamed after it had saved a file: its folder still goes
        Downloads.remove(id: "b_e73acdca20bf", name: "a new name", in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path(percentEncoded: false)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path(percentEncoded: false)), "another box's files stay")
    }

    func testANoIsKeptPerBoxAndForgottenWithIt() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "skyctl.tests." + UUID().uuidString))
        let url = URL(string: "https://x.ts.net")!
        Declined.add(url, to: "b_1", in: d)
        XCTAssertEqual(Declined.urls(of: "b_1", in: d), ["https://x.ts.net"])
        XCTAssertEqual(Declined.urls(of: "b_2", in: d), [])
        Declined.forget(box: "b_1", in: d)
        XCTAssertEqual(Declined.urls(of: "b_1", in: d), [])
    }

    @MainActor func testANameThatDoesNotResolveIsSaidAndAskedAgainOnATap() {
        let f = BoxFinder()
        f.boxes = [NearbyBox(id: "b_a", name: "A", url: nil), NearbyBox(id: "b_b", name: "B", url: URL(string: "http://b.local:8080")!)]
        f.unresolved("b_a"); f.unresolved("b_b")
        XCTAssertTrue(f.boxes[0].unresolved)
        XCTAssertFalse(f.boxes[1].unresolved, "a box with an address is not marked")
        f.retry("b_a")
        XCTAssertFalse(f.boxes[0].unresolved, "asked again")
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
        XCTAssertFalse(out.suffix(frame.count) == frame, "held until the box has said yes")
        XCTAssertEqual(try r.answered(upgraded: true), frame)
        XCTAssertEqual(try r.feed(frame), frame)
    }

    func testAfterARefusedUpgradeEveryRequestIsCheckedAgain() throws {
        let upgrade = Data("GET /api/ws HTTP/1.1\r\n\(ok)Upgrade: websocket\r\n\r\n".utf8)
        var r = make()
        _ = try r.feed(upgrade)
        XCTAssertEqual(try r.answered(upgraded: false), Data())
        XCTAssertThrowsError(try r.feed(Data("GET / HTTP/1.1\r\nHost: 127.0.0.1:5000\r\n\r\n".utf8)))
        var early = make()
        _ = try early.feed(upgrade + Data("GET / HTTP/1.1\r\nHost: 127.0.0.1:5000\r\n\r\n".utf8))
        XCTAssertThrowsError(try early.answered(upgraded: false))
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

    func testABoxThatIsGoneIsSaidInWordsThePageShowsAndTheAppHears() async throws {
        let relay = Relay(to: URL(string: "http://127.0.0.1:1/")!)!
        let said = Heard()
        relay.onReach = { said.add($0 ? "up" : "down") }
        let port = try await relay.start(preferring: nil)
        var rq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/x")!)
        rq.setValue("\(RequestRewriter.cookie)=\(relay.secret)", forHTTPHeaderField: "Cookie")
        rq.httpShouldHandleCookies = false
        let (body, r) = try await URLSession(configuration: .ephemeral).data(for: rq)
        let http = r as! HTTPURLResponse
        // a 502 and not a 503: the page reads a 503 of a sign-in as "the box is locked"; its `error` is what it shows
        XCTAssertEqual(http.statusCode, 502)
        XCTAssertEqual(http.value(forHTTPHeaderField: "X-SkyCtl-Relay"), "box-unreachable")
        XCTAssertEqual(String(decoding: body, as: UTF8.self), Relay.unreachableBody)
        XCTAssertEqual(said.all, ["down"])
        relay.stop()
    }

    func testTheAppHearsWhenTheBoxAnswersAgain() async throws {
        let to = Int(server.port!.rawValue)
        let relay = Relay(to: URL(string: "http://127.0.0.1:\(to)/")!)!
        let said = Heard()
        relay.onReach = { said.add($0 ? "up" : "down") }
        let port = try await relay.start(preferring: nil)
        _ = try await get(port, cookie: relay.secret)
        _ = try await get(port, cookie: relay.secret)
        XCTAssertEqual(said.all, ["up"], "said once, at the change")
        relay.stop()
    }
}

final class WarmUp: NSObject, WKNavigationDelegate, @unchecked Sendable {
    private let lock = NSLock(); private var done = false
    var finished: Bool { lock.withLock { done } }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { lock.withLock { done = true } }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { lock.withLock { done = true } }
}

final class Heard: @unchecked Sendable {
    private let lock = NSLock(); private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}

/// The page in the app's web view, from a small server on this device.
@MainActor
final class PageTests: XCTestCase {
    /// Opens a page that holds `script`, lets it run, and returns what the app wanted to open outside.
    private var saved: BoxStore?
    private func run(_ script: String, others: [Hello] = [], pings: Heard? = nil, then: (BoxSession) async throws -> Void) async throws {
        let server = try NWListener(using: .tcp, on: .any)
        server.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { d, _, _, _ in
                let path = String(decoding: d ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first ?? ""
                if path.hasPrefix("/ping") { pings?.add(String(path)) }
                let (type, body) = path == "/api/hello" ? ("application/json", #"{"box_id":"b_t","name":"T"}"#) : ("text/html", "<!doctype html><title>page</title><script>\(script)</script>")
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
        }
        let ready = expectation(description: "server")
        server.stateUpdateHandler = { if $0 == .ready { ready.fulfill() } }
        server.start(queue: .global())
        await fulfillment(of: [ready], timeout: 5)
        defer { server.cancel() }
        let store = BoxStore(file: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "boxes.json"))
        store.remember(Hello(box_id: "b_t", name: "T", version: nil), at: URL(string: "http://127.0.0.1:\(server.port!.rawValue)/")!)
        saved = store
        for o in others { store.remember(o, at: URL(string: "http://skybox.local:8080/")!) }
        let s = BoxSession(boxID: "b_t", store: store)
        s.connect()
        defer { s.close() }
        // the first page of a test process waits for WebKit's own processes and a new data store: 5 to 21 s were measured on a busy runner
        try await until(timeout: .seconds(60), "the first page") { s.web?.title == "page" }
        try await then(s)
    }

    /// WebKit's web content and network processes start once per test process; this pays that start before any test times a thing.
    private static var warmed = false
    override func setUp() async throws {
        guard !Self.warmed else { return }
        Self.warmed = true
        let web = WKWebView(frame: .init(x: 0, y: 0, width: 100, height: 100), configuration: { let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); return c }())
        let done = WarmUp()
        web.navigationDelegate = done
        web.loadHTMLString("<title>warm</title>", baseURL: nil)
        try await until(timeout: .seconds(60), "WebKit to start") { done.finished }
    }

    func testALinkToASavedBoxOpensItInTheApp() async throws {
        try await run("setTimeout(() => { location.href = 'http://skybox.local:8080/#/monitor&home=http%3A%2F%2F127.0.0.1%3A20001' }, 300)", others: [Hello(box_id: "b_u", name: "U", version: nil)]) { s in
            var shown: [(String, String?)] = [], outside: [URL] = []
            s.openBox = { shown.append(($0, $1)) }
            s.openOutside = { outside.append($0) }
            try await until { !shown.isEmpty }
            XCTAssertEqual(shown.map(\.0), ["b_u"])
            XCTAssertEqual(shown.first?.1, "/monitor&home=http%3A%2F%2F127.0.0.1%3A20001")
            XCTAssertEqual(outside, []); XCTAssertNil(s.question); XCTAssertEqual(s.web?.title, "page")
        }
    }

    /// The port is part of the page's origin: the page's settings and its keys for other boxes hang on it.
    func testAPortTakenForNowIsNotForgotten() async throws {
        try await run("") { s in
            let port = UInt16(s.web!.url!.port!)
            XCTAssertEqual(saved?.box("b_t")?.addresses.first?.relayPort, port)
            s.close()
            // another app on this device
            let other = socket(AF_INET, SOCK_STREAM, 0); var on: Int32 = 1
            setsockopt(other, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            defer { Darwin.close(other) }
            var a = sockaddr_in()
            (a.sin_family, a.sin_port, a.sin_addr.s_addr) = (sa_family_t(AF_INET), port.bigEndian, inet_addr("127.0.0.1"))
            try await until { withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(other, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0 }
            XCTAssertEqual(listen(other, 1), 0)
            s.connect()
            try await until { s.web?.title == "page" }
            XCTAssertNotEqual(s.web?.url?.port, Int(port))
            XCTAssertEqual(saved?.box("b_t")?.addresses.first?.relayPort, port)
        }
    }

    func testAPageNamesItsOwnBoxByItsPort() async throws {
        let store = BoxStore(file: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "boxes.json"))
        let a = store.remember(Hello(box_id: "b_t", name: "T", version: nil), at: URL(string: "http://skybox.local/")!)
        let first = Relay(to: a.url)!
        let port = try await first.start(preferring: nil)
        defer { first.stop() }
        XCTAssertLessThan(port, 49_152)
        store.setRelayPort(port, box: "b_t", address: a.id)
        XCTAssertEqual(store.box(at: URL(string: "http://127.0.0.1:\(port)/#fleet")!)?.id, "b_t")
        XCTAssertNil(store.box(at: URL(string: "http://127.0.0.1:\(port + 1)/#fleet")!))
    }

    /// Waits for a condition, never for a time; stops the test (it throws) when the deadline passes, so no later assertion runs without the page.
    private func until(timeout: Duration = .seconds(10), _ what: String = "it to happen", _ cond: () -> Bool) async throws {
        let end = ContinuousClock.now + timeout
        while !cond() {
            guard ContinuousClock.now < end else { XCTFail("timed out waiting for \(what)"); throw Timeout() }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
    private struct Timeout: Error {}

    func testAScriptCannotLeaveWithoutAsking() async throws {
        try await run("setTimeout(() => { location.href = 'https://outside.example/x' }, 300)") { s in
            var opened: [URL] = []
            s.openOutside = { opened.append($0) }
            try await until { s.question != nil }
            XCTAssertEqual(opened, [])
            XCTAssertTrue(s.question!.text.contains("outside.example"))
            s.question!.answer(true)
            try await until { !opened.isEmpty }
            XCTAssertEqual(opened.map(\.absoluteString), ["https://outside.example/x"])
            XCTAssertEqual(s.web?.title, "page")
        }
    }

    /// The page asks the box every 100 ms. Whatever iOS does to the relay's door in the background, nothing may leave the page between `pause()` and the door being ours again.
    func testThePageSendsNothingFromTheBackgroundUntilTheDoorIsOursAgain() async throws {
        let pings = Heard()
        try await run("setInterval(() => fetch('/ping?' + Date.now()).catch(() => {}), 100)", pings: pings) { s in
            try await until(timeout: .seconds(30), "pings") { pings.all.count >= 3 }
            s.pause()
            // requests already on their way arrive; after them, nothing
            var n = pings.all.count
            for _ in 0..<5 { try await Task.sleep(for: .milliseconds(300)); let now = pings.all.count; if now == n { break }; n = now }
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertEqual(pings.all.count, n, "a blocked page sent a request")
            s.resumed()
            try await until(timeout: .seconds(30), "the page to ask again") { pings.all.count > n }
        }
    }

    func testAStrangerOnTheRelaysPortNeverHearsFromThePage() async throws {
        let pings = Heard(), strangers = Heard()
        try await run("setInterval(() => fetch('/ping?' + Date.now()).catch(() => {}), 100)", pings: pings) { s in
            try await until(timeout: .seconds(30), "pings") { pings.all.count >= 3 }
            let oldPort = try XCTUnwrap(s.relay?.doorPort)
            s.pause()
            s.relay!.stop()
            // another app takes the port
            let tcp = NWProtocolTCP.Options()
            let params = NWParameters(tls: nil, tcp: tcp)
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: oldPort)!)
            params.allowLocalEndpointReuse = true
            var stranger: NWListener?
            for _ in 0..<50 where stranger == nil {
                if let l = try? NWListener(using: params) {
                    l.newConnectionHandler = { c in strangers.add("connection"); c.cancel() }
                    let up = expectation(description: "stranger")
                    l.stateUpdateHandler = { if $0 == .ready { up.fulfill() } }
                    l.start(queue: .global())
                    if await XCTWaiter.fulfillment(of: [up], timeout: 1) == .completed { stranger = l } else { l.cancel() }
                }
                if stranger == nil { try await Task.sleep(for: .milliseconds(100)) }
            }
            let held = try XCTUnwrap(stranger, "the test could not take the port")
            defer { held.cancel() }
            s.resumed()
            // the session loads the page again from a relay of its own, on another port
            try await until(timeout: .seconds(30), "a new relay") { (s.relay?.doorPort).map { $0 != oldPort } ?? false }
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(strangers.all, [], "the page reached the other app")
        }
    }

    func testAPromptOfThePageIsAskedAndAnswered() async throws {
        try await run("setTimeout(() => { document.title = prompt('Name?', 'dflt') ?? 'cancelled' }, 300)") { s in
            try await until(timeout: .seconds(30), "the question") { s.question != nil }
            XCTAssertEqual(s.question?.text, "Name?"); XCTAssertEqual(s.question?.asksText, true); XCTAssertEqual(s.reply, "dflt")
            s.reply = "typed"
            s.question?.answer(true)
            try await until(timeout: .seconds(30), "the page to have the answer") { s.web?.title == "typed" }
        }
    }

    func testStorageThatNobodySavedGoesAndTheRestStays() async throws {
        let store = BoxStore(file: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "boxes.json"))
        let saved = store.remember(Hello(box_id: "b_t", name: "T", version: nil), at: URL(string: "http://a.local/")!).id, lost = UUID()
        for id in [saved, lost] {
            let cookie = HTTPCookie(properties: [.name: "a", .value: "b", .domain: "a.local", .path: "/", .maximumAge: "9999"])!
            await WKWebsiteDataStore(forIdentifier: id).httpCookieStore.setCookie(cookie)
        }
        var ids: [UUID] = []
        for _ in 0..<50 {
            await WebStorage.sweep(store)
            ids = await WKWebsiteDataStore.allDataStoreIdentifiers
            if !ids.contains(lost) { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertFalse(ids.contains(lost)); XCTAssertTrue(ids.contains(saved))
        await WebStorage.erase([saved], pause: .milliseconds(200))
        ids = await WKWebsiteDataStore.allDataStoreIdentifiers
        XCTAssertFalse(ids.contains(saved))
    }

    func testWindowsAndDataPagesWithoutATapDoNothing() async throws {
        try await run("setTimeout(() => { window.open('https://outside.example/'); location.href = 'data:text/html,<title>gone</title>' }, 300)") { s in
            var opened: [URL] = []
            s.openOutside = { opened.append($0) }
            // the page is up (run() waited for its title); the script fires after 300 ms, so 2 s is the window in which nothing may happen
            try await Task.sleep(for: .seconds(2))
            XCTAssertEqual(opened, []); XCTAssertNil(s.question); XCTAssertEqual(s.web?.title, "page")
        }
    }
}

final class SideMarginTests: XCTestCase {
    func testButtonsStandInTheMarginOnlyWhereThereIsOne() {
        XCTAssertEqual(SideMargin.edge(leading: 62, trailing: 62, short: true), .leading)
        XCTAssertEqual(SideMargin.edge(leading: 47, trailing: 47, short: true), .leading) // iPhone 14
        XCTAssertEqual(SideMargin.edge(leading: 382, trailing: 62, short: true), .trailing) // the list of boxes is open
        XCTAssertEqual(SideMargin.edge(leading: 0, trailing: 62, short: true), .trailing)
        XCTAssertNil(SideMargin.edge(leading: 0, trailing: 0, short: true)) // an iPhone with a Home button
        XCTAssertNil(SideMargin.edge(leading: 62, trailing: 62, short: false))
    }
}

/// What the store and App Review read from the app's own files: the manifest, the keys of the plist, the local-network rules.
final class StoreReadinessTests: XCTestCase {
    private func plist(_ name: String, in bundle: Bundle = .main) throws -> [String: Any] {
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: name == "PrivacyInfo" ? "xcprivacy" : "plist"), name)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
    }

    func testPrivacyManifestSaysNothingIsCollectedOrTracked() throws {
        let m = try plist("PrivacyInfo")
        XCTAssertEqual(m["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((m["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((m["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        let used = (m["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []).reduce(into: [String: [String]]()) { $0[$1["NSPrivacyAccessedAPIType"] as? String ?? ""] = $1["NSPrivacyAccessedAPITypeReasons"] as? [String] }
        XCTAssertEqual(used["NSPrivacyAccessedAPICategoryUserDefaults"], ["CA92.1"])
        XCTAssertEqual(used["NSPrivacyAccessedAPICategoryDiskSpace"], ["E174.1"])
    }

    func testATSIsNotOpenedUpAndKeepsOnlyWhatIsNeeded() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let ats = try XCTUnwrap(info["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertNil(ats["NSAllowsArbitraryLoads"]); XCTAssertNil(ats["NSAllowsArbitraryLoadsInWebContent"])
        XCTAssertEqual(ats["NSAllowsLocalNetworking"] as? Bool, true)
        // NSAllowsLocalNetworking already covers 10/8, 172.16/12, 192.168/16 and 169.254/16 (the test above proves it); only the tailnet range 100.64/10 needs its own key
        let domains = try XCTUnwrap(ats["NSExceptionDomains"] as? [String: [String: Any]])
        XCTAssertEqual(Set(domains.keys), ["lan", "home.arpa", "internal", "100.64.0.0/10"])
        for (name, d) in domains { if name.contains("/") == false { XCTAssertEqual(d["NSIncludesSubdomains"] as? Bool, true) }; XCTAssertEqual(d["NSExceptionAllowsInsecureHTTPLoads"] as? Bool, true) }
    }

    func testEncryptionIsExemptAndBonjourIsTheServiceTheFinderBrowses() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(info["ITSAppUsesNonExemptEncryption"] as? Bool, false)
        XCTAssertEqual(info["NSBonjourServices"] as? [String], ["_skyctl._tcp"])
        for key in ["NSLocalNetworkUsageDescription", "NSCameraUsageDescription", "NSLocationWhenInUseUsageDescription"] { XCTAssertFalse((info[key] as? String ?? "").isEmpty, key) }
    }

    func testPrivateNamesAreAcceptedAndThisDeviceIsNot() {
        for h in ["http://box.lan", "http://box.sub.home.arpa:8080", "http://box.internal", "http://box.local"] { XCTAssertNotNil(BoxAddress.parse(h), h) }
        for h in ["http://127.0.0.1:8080", "127.0.0.1", "http://localhost", "http://127.255.255.254"] { XCTAssertNil(BoxAddress.parse(h), h) }
        XCTAssertNil(BoxAddress.parse("http://box.example.lan.example.com"))
    }

    func testBonjourNamesLoseBidiAndControlCharacters() {
        XCTAssertEqual(Hello.clean("Roof\u{202E}gnp\u{200B}\u{2066}x\u{0}\u{1B}[2J"), "Roofgnpx[2J")
        XCTAssertEqual(Hello.clean("\u{202E}\u{200F}"), "")
    }
}
