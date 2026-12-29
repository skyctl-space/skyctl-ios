import SwiftUI

@main
struct SpikeApp: App {
    var body: some Scene { WindowGroup { HomeView() } }
}

struct Target: Identifiable, Hashable { let url: URL; var id: URL { url } }

struct HomeView: View {
    @StateObject private var finder = BoxFinder()
    @State private var typed = "http://"
    @State private var open: Target?

    var body: some View {
        NavigationStack {
            List {
                Section("Nearby (\(finder.state))") {
                    if finder.boxes.isEmpty { Text("Nothing found yet").foregroundStyle(.secondary) }
                    ForEach(finder.boxes) { box in
                        Button { open = box.url.map(Target.init) } label: {
                            VStack(alignment: .leading) {
                                Text(box.name)
                                Text("\(box.boxID) · \(box.version) · \(box.url?.absoluteString ?? "resolving")").font(.caption).foregroundStyle(.secondary)
                            }
                        }.disabled(box.url == nil)
                    }
                }
                Section("Address") {
                    TextField("http://…", text: $typed).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button("Open") { if let u = URL(string: typed), u.host != nil { open = Target(url: u) } }
                }
            }
            .navigationTitle("SkyCtl Phase 0")
            .navigationDestination(item: $open) { BoxPage(url: $0.url) }
        }
        .onAppear {
            finder.start()
            // simulator tests: launch with `-url http://…`
            if let s = UserDefaults.standard.string(forKey: "url"), let u = URL(string: s) { open = Target(url: u) }
        }
    }
}
