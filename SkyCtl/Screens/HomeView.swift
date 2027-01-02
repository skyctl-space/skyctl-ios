import SwiftUI
import WebKit

/// The boxes on the left (iPad) or first (iPhone), the open box's page beside or after them.
struct HomeView: View {
    @EnvironmentObject private var store: BoxStore
    @EnvironmentObject private var finder: BoxFinder
    @Environment(\.scenePhase) private var scene
    @State private var selected: String?
    /// Where the box opens: a scanned pairing code, or the place a link named. For that box alone, and once.
    @State private var place: Place?
    private struct Place { let box: String; let fragment: String }
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var adding: AddRequest?
    @State private var info: SavedBox?
    @State private var online: [String: Bool] = [:]

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            list
                .navigationTitle("SkyCtl")
                .toolbar { Button("Add", systemImage: "plus") { adding = AddRequest() } }
        } detail: {
            if let id = selected, store.box(id) != nil {
                let fragment = place.flatMap { $0.box == id ? $0.fragment : nil }
                BoxView(session: BoxSession(boxID: id, store: store, fragment: fragment), columns: $columns, open: show) { selected = nil }.id(id + (fragment ?? ""))
            } else {
                ContentUnavailableView("Choose a box", systemImage: "scope", description: Text("Your SkyCtl boxes are in the list."))
            }
        }
        .sheet(item: $adding) { AddBoxView(request: $0) { show($0, $1) }.tint(.skyAccent) }
        .sheet(item: $info) { box in BoxInfoView(boxID: box.id) { if selected == box.id { selected = nil } } }
        .alert("SkyCtl", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) { Button("OK") {} } message: { Text(store.problem ?? "") }
        .onChange(of: scene, initial: true) { _, now in
            if now == .active { finder.start(); Task { await check() } } else if now == .background { finder.stop() }
        }
        .onChange(of: selected) { _, now in
            // upright, an iPad gives the page the whole width; with nothing open the list is what there is to see
            // a list that stays over the page is in the way on an iPad on its side: the button in the page's bar brings it back
            columns = now == nil ? .all : .detailOnly
            if place?.box != now { place = nil }
            if now == nil { Task { await check() } }
        }
        #if DEBUG
        .task { if let text = UserDefaults.standard.string(forKey: "open") { adding = AddRequest(text: text, now: true) } }
        #endif
    }

    private func show(_ id: String, _ fragment: String?) { place = fragment.map { Place(box: id, fragment: $0) }; selected = id }

    private var nearby: [NearbyBox] { finder.boxes.filter { store.box($0.id) == nil } }

    private var list: some View {
        List(selection: $selected) {
            if !store.boxes.isEmpty {
                Section("My boxes") {
                    ForEach(store.boxes) { box in
                        NavigationLink(value: box.id) { row(box) }
                            .swipeActions { Button("Details") { info = box } }
                            .contextMenu { Button("Details", systemImage: "info.circle") { info = box } }
                    }
                }
            }
            Section {
                ForEach(nearby) { box in
                    Button { if let u = box.url { adding = AddRequest(text: u.absoluteString, now: true) } else { finder.retry(box.id) } } label: {
                        HStack {
                            Label { Text(box.name) } icon: { Image(systemName: "antenna.radiowaves.left.and.right").accessibilityHidden(true) }
                            Spacer()
                            if box.unresolved { Text("Not answering").font(.caption).foregroundStyle(.secondary) }
                            else if box.url == nil { ProgressView() } else { Text("Add").foregroundStyle(.tint) }
                        }
                    }.disabled(box.url == nil && !box.unresolved).foregroundStyle(.primary)
                }
                if finder.denied {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("SkyCtl may not look at your local network, so it cannot find or open boxes on it.")
                        Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                    }
                } else if nearby.isEmpty {
                    HStack { Text(store.boxes.isEmpty ? "Looking for boxes…" : "No other boxes found").foregroundStyle(.secondary); Spacer(); if store.boxes.isEmpty { ProgressView() } }
                }
            } header: { Text("On this network") } footer: {
                Text("A box somewhere else, or SkyCtl on a Mac or Windows computer, is not found by itself: add it with + and its address or QR code.")
            }
        }
        .refreshable { await check() }
    }

    private func row(_ box: SavedBox) -> some View {
        HStack {
            Circle().fill(online[box.id] == true ? .green : .gray).frame(width: 9, height: 9)
            VStack(alignment: .leading) {
                Text(box.name)
                Text(online[box.id].map { $0 ? "Online" : "Not reachable" } ?? "Checking…").font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }

    private func check() async {
        await withTaskGroup(of: (String, Bool).self) { group in
            for box in store.boxes { group.addTask { (box.id, await Connector.connect(box.addresses.map(\.url), expecting: box.id, grace: .zero).found != nil) } }
            for await (id, up) in group { online[id] = up }
        }
    }
}

/// The addresses of a box, and forgetting it.
struct BoxInfoView: View {
    @EnvironmentObject private var store: BoxStore
    @Environment(\.dismiss) private var dismiss
    let boxID: String
    let forgotten: () -> Void
    @State private var sure = false

    var body: some View {
        NavigationStack {
            List {
                if let box = store.box(boxID) {
                    Section {
                        ForEach(box.addresses) { a in
                            VStack(alignment: .leading) { Text(a.url.absoluteString).font(.callout); Text(a.kind.label).font(.caption).foregroundStyle(.secondary) }
                                .deleteDisabled(box.addresses.count == 1)
                        }.onDelete { rows in let gone = rows.flatMap { store.forget(address: box.addresses[$0].id, of: boxID) }; Task { await WebStorage.erase(gone) } }
                    } header: { Text("Addresses") } footer: { Text("SkyCtl tries all of them and takes the best that answers. Each address has its own sign-in.") }
                    Section { Button("Forget this box", role: .destructive) { sure = true } }
                }
            }
            .navigationTitle(store.box(boxID)?.name ?? "").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Forget this box?", isPresented: $sure, titleVisibility: .visible) {
                Button("Forget", role: .destructive) {
                    forgotten()
                    // what the box saved on this device goes with it: its sign-in, its downloads and the addresses it was told No to
                    Downloads.remove(id: boxID, name: store.box(boxID)?.name ?? "")
                    Declined.forget(box: boxID)
                    let gone = store.forget(boxID); dismiss(); Task { await WebStorage.erase(gone) }
                }
            } message: { Text("Its addresses, sign-in and downloaded files are removed from this device. Nothing changes on the box.") }
        }
    }
}
