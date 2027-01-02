import Foundation

struct SavedAddress: Codable, Identifiable, Hashable {
    /// Also names this address's own web storage: a sign-in never moves from one address to another.
    var id = UUID()
    let url: URL
    /// The relay's port. It is part of the page's origin, so it stays the same or the page forgets its settings.
    var relayPort: UInt16?
    var kind: AddressKind { BoxAddress.kind(of: url) }
}

extension SavedAddress {
    /// A key that a file does not have gets its default, so a file of another version of the app is still read.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(), url: try c.decode(URL.self, forKey: .url), relayPort: try? c.decodeIfPresent(UInt16.self, forKey: .relayPort))
    }
}

struct SavedBox: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var addresses: [SavedAddress]
}

/// The file: a version, and the boxes. The first builds wrote the bare list.
private struct BoxFile: Codable {
    var version = 1
    let boxes: [Entry]
    /// One box, or nil for one that cannot be read: it must not take the others with it.
    struct Entry: Codable {
        let box: SavedBox?
        init(_ b: SavedBox) { box = b }
        init(from d: Decoder) { box = try? SavedBox(from: d) }
        func encode(to e: Encoder) throws { try box.encode(to: e) }
    }
}

/// The remembered boxes, in one small file. No password, key or pairing code is ever in it.
@MainActor
final class BoxStore: ObservableObject {
    @Published private(set) var boxes: [SavedBox] = []
    /// Set when the file could not be written: the person would otherwise lose boxes without knowing.
    @Published var problem: String?
    /// False when something in the file could not be read: what belongs to no known box may then still belong to a lost one.
    private(set) var readWhole = true
    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "boxes.json")) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        let json = JSONDecoder()
        let entries = (try? json.decode(BoxFile.self, from: data))?.boxes ?? (try? json.decode([BoxFile.Entry].self, from: data))
        boxes = entries?.compactMap(\.box) ?? []
        if boxes.count == entries?.count { return }
        // keep the file as it was beside the new one
        readWhole = false
        try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970))"))
        problem = boxes.isEmpty ? String(localized: "The list of saved boxes could not be read, so it starts empty.") : String(localized: "Some saved boxes could not be read. Add them again.")
        save()
    }

    func box(_ id: String) -> SavedBox? { boxes.first { $0.id == id } }

    /// The box that a link in a page leads to: by an address we saved, or by the port this app gave it on 127.0.0.1 (how a page shown here names its own box).
    func box(at url: URL) -> SavedBox? {
        if url.scheme == "http", url.host() == "127.0.0.1" {
            guard let p = url.port.flatMap(UInt16.init(exactly:)) else { return nil }
            return boxes.first { $0.addresses.contains { $0.relayPort == p } }
        }
        guard let base = BoxAddress.parse(url.absoluteString)?.base else { return nil }
        return boxes.first { $0.addresses.contains { $0.url == base } }
    }

    /// Remembers that this box answered at this address.
    @discardableResult
    func remember(_ hello: Hello, at url: URL) -> SavedAddress {
        let i = boxes.firstIndex { $0.id == hello.box_id } ?? {
            boxes.append(SavedBox(id: hello.box_id, name: hello.name, addresses: []))
            return boxes.count - 1
        }()
        boxes[i].name = hello.name
        let address = boxes[i].addresses.first { $0.url == url } ?? {
            let a = SavedAddress(url: url)
            boxes[i].addresses.append(a)
            return a
        }()
        save()
        return address
    }

    func setRelayPort(_ port: UInt16, box: String, address: UUID) {
        guard let i = boxes.firstIndex(where: { $0.id == box }), let j = boxes[i].addresses.firstIndex(where: { $0.id == address }), boxes[i].addresses[j].relayPort != port else { return }
        boxes[i].addresses[j].relayPort = port
        save()
    }

    /// Both return the web storage that has to go too.
    func forget(_ box: String) -> [UUID] {
        let gone = self.box(box)?.addresses.map(\.id) ?? []
        boxes.removeAll { $0.id == box }
        save()
        return gone
    }

    func forget(address: UUID, of box: String) -> [UUID] {
        guard let i = boxes.firstIndex(where: { $0.id == box }), boxes[i].addresses.count > 1 else { return [] }
        boxes[i].addresses.removeAll { $0.id == address }
        save()
        return [address]
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(BoxFile(boxes: boxes.map(BoxFile.Entry.init))).write(to: file, options: .atomic)
        } catch { problem = String(localized: "The saved boxes could not be stored: \(error.localizedDescription)") }
    }
}
