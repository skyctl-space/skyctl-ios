import Foundation

struct SavedAddress: Codable, Identifiable, Hashable {
    /// Also names this address's own web storage: a sign-in never moves from one address to another.
    var id = UUID()
    let url: URL
    /// The relay's port. It is part of the page's origin, so it stays the same or the page forgets its settings.
    var relayPort: UInt16?
    var kind: AddressKind { BoxAddress.kind(of: url) }
}

struct SavedBox: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var addresses: [SavedAddress]
}

/// The remembered boxes, in one small file. No password, key or pairing code is ever in it.
@MainActor
final class BoxStore: ObservableObject {
    @Published private(set) var boxes: [SavedBox] = []
    /// Set when the file could not be written: the person would otherwise lose boxes without knowing.
    @Published var problem: String?
    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "boxes.json")) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        do { boxes = try JSONDecoder().decode([SavedBox].self, from: data) } catch {
            // keep the unreadable file beside the new one
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970))"))
            problem = String(localized: "The list of saved boxes could not be read, so it starts empty.")
        }
    }

    func box(_ id: String) -> SavedBox? { boxes.first { $0.id == id } }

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
            try JSONEncoder().encode(boxes).write(to: file, options: .atomic)
        } catch { problem = String(localized: "The saved boxes could not be stored: \(error.localizedDescription)") }
    }
}
