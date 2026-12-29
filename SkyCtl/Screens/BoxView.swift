import SwiftUI
import WebKit

/// A box's page under one slim bar: the page is laid out for the whole screen, so the app takes as little of it as it can.
struct BoxView: View {
    @StateObject private var session: BoxSession
    @EnvironmentObject private var store: BoxStore
    @EnvironmentObject private var finder: BoxFinder
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.scenePhase) private var scene
    @AppStorage("keepAwake") private var keepAwake = true
    @Binding var columns: NavigationSplitViewVisibility
    let leave: () -> Void

    init(session: @autoclosure @escaping () -> BoxSession, columns: Binding<NavigationSplitViewVisibility>, leave: @escaping () -> Void) {
        _session = StateObject(wrappedValue: session())
        _columns = columns
        self.leave = leave
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            // in a strip of their own, never over the page: it has a STOP button
            offer
            download
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.skyBackground)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .onAppear { session.connect(); awake() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; session.close() }
        .onChange(of: keepAwake) { awake() }
        .onChange(of: scene) { _, now in if now == .active { session.resumed(); awake() } }
        .alert(store.box(session.boxID)?.name ?? "SkyCtl", isPresented: Binding(get: { session.question != nil }, set: { if !$0 { session.question = nil } }), presenting: session.question) { q in
            if q.cancels { Button("Cancel", role: .cancel) { q.answer(false) } }
            Button("OK") { q.answer(true) }
        } message: { Text($0.text) }
    }

    private func awake() { UIApplication.shared.isIdleTimerDisabled = keepAwake }

    private var bar: some View {
        HStack(spacing: 8) {
            if width == .compact {
                Button("Boxes", systemImage: "chevron.left", action: leave)
            } else {
                Button("Boxes", systemImage: "sidebar.left") { withAnimation { columns = columns == .detailOnly ? .all : .detailOnly } }
            }
            Text(store.box(session.boxID)?.name ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
            if case .open(let a) = session.phase { Text(a.kind.label).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            Menu("More", systemImage: "ellipsis") {
                Button("Reload", systemImage: "arrow.clockwise") { session.web?.reload() }.disabled(session.web == nil)
                Button("Connect again", systemImage: "network") { session.connect() }
                Toggle("Keep the screen on", systemImage: "sun.max", isOn: $keepAwake)
            }
        }
        .labelStyle(BarIcon())
        .padding(.horizontal, 6)
        .frame(height: height == .compact ? 32 : 40)
    }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .connecting: ProgressView("Connecting…")
        case .open: if let web = session.web { WebPage(web: web).ignoresSafeArea(.container, edges: [.bottom, .horizontal]).id(ObjectIdentifier(web)) }
        case .failed(let failures): failed(failures)
        case .stopped:
            ContentUnavailableView {
                Label("The page keeps stopping", systemImage: "exclamationmark.triangle")
            } description: { Text("This device may be short of memory. Close other apps, then try again. The box goes on with what it is doing.") } actions: {
                Button("Try again") { session.connect() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func failed(_ failures: [Failure]) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                Text("The box does not answer").font(.title3.bold())
                Text("Check that it is on, and that this device is on its network or connected to Tailscale.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Try again") { session.connect() }.buttonStyle(.borderedProminent)
                // asked, not done silently: anybody on the network can announce a box
                if let box = store.box(session.boxID), let near = finder.boxes.first(where: { $0.id == box.id })?.url, !box.addresses.contains(where: { $0.url == near }) {
                    Button("Use the address found on this network: \(near.host() ?? "")") { store.remember(Hello(box_id: box.id, name: box.name, version: nil), at: near); session.connect() }
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(failures) { f in VStack(alignment: .leading) { Text(f.url.absoluteString).font(.caption.monospaced()); Text(f.reason).font(.caption).foregroundStyle(.secondary) } }
                }.frame(maxWidth: 420, alignment: .leading)
            }.padding(24).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var offer: some View {
        if let o = session.offer {
            card {
                VStack(alignment: .leading, spacing: 4) {
                    Text(BoxAddress.kind(of: o.url) == .tailscale ? "Remember its Tailscale address too, for when you are away?" : "Remember its Secure address too?").font(.subheadline)
                    Text(o.url.host() ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("No") { session.decline(o) }
                Button("Remember") { session.remember(o) }.buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private var download: some View {
        switch session.download {
        case .running(let d, let name)?:
            card { ProgressView(d.progress).font(.caption).accessibilityLabel(name); Button("Cancel") { d.cancel { _ in }; session.download = nil } }
        case .done(let url)?:
            card { Text(url.lastPathComponent).font(.subheadline).lineLimit(2); Spacer(); ShareLink("Share", item: url); Button("Done") { session.download = nil } }
        case .failed(let why)?:
            card { Text(why).font(.subheadline); Spacer(); Button("OK") { session.download = nil } }
        case nil: EmptyView()
        }
        if let why = session.refused { card { Text(why).font(.subheadline); Spacer(); Button("OK") { session.refused = nil } } }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 12, content: content).padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity).background(Color.white.opacity(0.08))
    }
}

/// An icon with a full-size touch target in a bar that is lower than one.
private struct BarIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration).labelStyle(.iconOnly).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(.rect) }
}

private struct WebPage: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
