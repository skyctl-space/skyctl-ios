import SwiftUI
import WebKit

/// The boxes on the left (iPad) or first (iPhone), the open box's page beside or after them.
struct HomeView: View {
    @EnvironmentObject private var store: BoxStore
    @EnvironmentObject private var finder: BoxFinder
    @EnvironmentObject private var news: NewsStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.horizontalSizeClass) private var width
    @State private var showSteps = false
    @State private var selected: String?
    @State private var pairing: String?
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var adding: AddRequest?
    @State private var info: SavedBox?
    @State private var online: [String: Bool] = [:]

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            list
                .navigationTitle("SkyCtl")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { menu }
                    ToolbarItem(placement: .primaryAction) { Button("Add", systemImage: "plus") { adding = AddRequest() } }
                }
        } detail: {
            if let id = selected, store.box(id) != nil {
                BoxView(session: BoxSession(boxID: id, store: store, pairing: pairing), columns: $columns) { selected = nil }.id(id + (pairing ?? ""))
            } else if store.boxes.isEmpty {
                // an iPad with nothing saved: the steps take the big column, the list beside them looks for boxes
                ScrollView { WelcomeView(large: true).padding(32).frame(maxWidth: .infinity) }
            } else {
                ContentUnavailableView("Choose a box", systemImage: "scope", description: Text("Your SkyCtl boxes are in the list."))
            }
        }
        .sheet(item: $adding) { AddBoxView(request: $0) { id, code in pairing = code; selected = id }.tint(.skyAccent) }
        .sheet(isPresented: $showSteps) { WelcomeSheet().tint(.skyAccent) }
        .sheet(item: $info) { box in BoxInfoView(boxID: box.id) { if selected == box.id { selected = nil } } }
        .alert("SkyCtl", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) { Button("OK") {} } message: { Text(store.problem ?? "") }
        .onChange(of: scene, initial: true) { _, now in
            if now == .active { if browse { finder.start() }; Task { await check() }; Task { await news.refresh(force: false) } } else if now == .background { finder.stop() }
        }
        .onChange(of: selected) { _, now in
            // upright, an iPad gives the page the whole width; with nothing open the list is what there is to see
            columns = now == nil ? .all : .automatic
            if now == nil { pairing = nil; Task { await check() } }
        }
        #if DEBUG
        .task { if let text = UserDefaults.standard.string(forKey: "open") { adding = AddRequest(text: text, now: true) } }
        #endif
    }

    /// Debug builds can be started without looking at the network (screenshots from the command line: no permission question on top).
    private var browse: Bool {
        #if DEBUG
        return !UserDefaults.standard.bool(forKey: "noBrowse")
        #else
        return true
        #endif
    }

    private var nearby: [NearbyBox] { finder.boxes.filter { store.box($0.id) == nil } }

    private var list: some View {
        List(selection: $selected) {
            // the news question first until it is answered, so a first launch sees it without scrolling (the switch stays in the menu)
            if news.choice == .unasked {
                Section { NewsQuestion() } header: { Text("SkyCtl news") }
            }
            // a phone with nothing saved: the steps first (on an iPad they fill the detail column)
            if store.boxes.isEmpty && width == .compact {
                Section { WelcomeView().padding(.vertical, 8) }
            }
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
                    Button { if let u = box.url { adding = AddRequest(text: u.absoluteString, now: true) } } label: {
                        HStack { Label(box.name, systemImage: "antenna.radiowaves.left.and.right"); Spacer(); if box.url == nil { ProgressView() } else { Text("Add").foregroundStyle(.tint) } }
                    }.disabled(box.url == nil).foregroundStyle(.primary)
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
            if news.choice == .on && !news.items.isEmpty {
                Section {
                    ForEach(news.items) { NewsRow(item: $0) }
                } header: { Text("SkyCtl news") } footer: { Text("From skyctl.app. Switch it off in the menu.") }
            }
        }
        .refreshable { await check(); await news.refresh(force: true) }
    }

    /// The steps again, and the news switch.
    private var menu: some View {
        Menu {
            Button("Getting started", systemImage: "questionmark.circle") { showSteps = true }
            Toggle(isOn: Binding(get: { news.choice == .on }, set: { news.set($0) })) { Label("Show SkyCtl news", systemImage: "newspaper") }
            Link(destination: URL(string: "https://skyctl.app/privacy/")!) { Label("Privacy", systemImage: "hand.raised") }
        } label: { Label("More", systemImage: "ellipsis.circle") }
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
                Button("Forget", role: .destructive) { forgotten(); let gone = store.forget(boxID); dismiss(); Task { await WebStorage.erase(gone) } }
            } message: { Text("Its addresses and sign-in are removed from this device. Nothing changes on the box.") }
        }
    }
}
