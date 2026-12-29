import Foundation

/// `GET /api/hello`: who a box is, answered without a sign-in.
struct Hello: Codable, Equatable, Sendable {
    let box_id: String
    let name: String
    let version: String?

    /// A name is somebody else's text: one short line, without characters that are not seen or that turn the text around.
    static func clean(_ s: String) -> String { String(s.components(separatedBy: .controlCharacters.union(.newlines)).joined().trimmingCharacters(in: .whitespaces).prefix(60)) }
}

enum ConnectError: LocalizedError, Equatable {
    case notABox, otherBox(String)
    var errorDescription: String? {
        switch self {
        case .notABox: String(localized: "Something answered, but it is not SkyCtl.")
        case .otherBox(let name): String(localized: "Another box answered here: \(name).")
        }
    }
}

typealias Probe = @Sendable (URL) async throws -> Hello

enum HelloClient {
    /// A redirect could lead anywhere, so none is followed.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.timeoutIntervalForResource = 8
        c.httpShouldSetCookies = false
        c.urlCache = nil
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static let probe: Probe = { base in
        let (data, response) = try await session.data(from: base.appending(path: "api/hello"))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 65_536, let raw = try? JSONDecoder().decode(Hello.self, from: data),
              raw.box_id.range(of: "^[A-Za-z0-9_]{1,64}$", options: .regularExpression) != nil else { throw ConnectError.notABox }
        let name = Hello.clean(raw.name)
        return Hello(box_id: raw.box_id, name: name.isEmpty ? raw.box_id : name, version: raw.version.map { String($0.prefix(60)) })
    }
}

struct Failure: Identifiable { let url: URL; let reason: String; var id: URL { url } }

enum Connector {
    struct Outcome { var found: (url: URL, hello: Hello)?; var failures: [Failure] }

    /// Asks every address at once and takes the best that answers. A better address that is still silent gets `grace` more once another has answered.
    /// `expecting`: the box id. It catches a mix-up (a new DHCP lease), it does not prove who the box is.
    static func connect(_ urls: [URL], expecting id: String?, grace: Duration = .milliseconds(1200), probe: @escaping Probe = HelloClient.probe) async -> Outcome {
        let ranked = urls.enumerated().sorted { (BoxAddress.kind(of: $0.element), $0.offset) < (BoxAddress.kind(of: $1.element), $1.offset) }.map(\.element)
        enum Event { case answer(Int, Result<Hello, Error>), graceOver }
        return await withTaskGroup(of: Event.self) { group in
            for (i, url) in ranked.enumerated() {
                group.addTask {
                    do {
                        let h = try await probe(url)
                        if let id, h.box_id != id { throw ConnectError.otherBox(h.name) }
                        return .answer(i, .success(h))
                    } catch { return .answer(i, .failure(error)) }
                }
            }
            var pending = Set(ranked.indices), best: (Int, Hello)?, failures: [Failure] = [], waiting = false
            func outcome() -> Outcome { Outcome(found: best.map { (ranked[$0.0], $0.1) }, failures: failures) }
            while !pending.isEmpty, let event = await group.next() {
                switch event {
                case .graceOver: group.cancelAll(); return outcome()
                case .answer(let i, .failure(let e)):
                    pending.remove(i)
                    failures.append(Failure(url: ranked[i], reason: e.localizedDescription))
                case .answer(let i, .success(let h)):
                    pending.remove(i)
                    if best.map({ i < $0.0 }) ?? true { best = (i, h) }
                }
                if let b = best {
                    if !pending.contains(where: { $0 < b.0 }) { group.cancelAll(); return outcome() }
                    if !waiting { waiting = true; group.addTask { try? await Task.sleep(for: grace); return .graceOver } }
                }
            }
            group.cancelAll()
            return outcome()
        }
    }
}
