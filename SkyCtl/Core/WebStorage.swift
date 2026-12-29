import WebKit

/// The sign-in and the page's settings that belong to saved addresses.
@MainActor
enum WebStorage {
    /// Storage that a web view still holds cannot be removed, so this tries again. What is left after that goes at the next start (`sweep`).
    static func erase(_ ids: [UUID], tries: Int = 10, pause: Duration = .seconds(1)) async {
        for id in ids {
            for _ in 0..<tries {
                do { try await WKWebsiteDataStore.remove(forIdentifier: id); break } catch { try? await Task.sleep(for: pause) }
            }
        }
    }

    /// Removes the storage of addresses that nobody has saved any more.
    static func sweep(_ store: BoxStore) async {
        guard store.readWhole else { return }
        // starts WebKit: asked for the identifiers before that, it crashes (iOS 27.2)
        _ = WKWebsiteDataStore.default()
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers where !store.boxes.contains(where: { $0.addresses.contains { $0.id == id } }) {
            try? await WKWebsiteDataStore.remove(forIdentifier: id)
        }
    }
}
