import SwiftUI
import WebKit

/// A box's page under one slim bar: the page is laid out for the whole screen, so the app takes as little of it as it can.
/// On an iPhone on its side the bar goes away and its two buttons stand in the empty margin beside the camera (`SideMargin`).
struct BoxView: View {
    @StateObject private var session: BoxSession
    @EnvironmentObject private var store: BoxStore
    @EnvironmentObject private var finder: BoxFinder
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.scenePhase) private var scene
    @AppStorage("keepAwake") private var keepAwake = true
    @Binding var columns: NavigationSplitViewVisibility
    @State private var insets = EdgeInsets()
    /// shows another box, at a place in its page
    let open: (String, String?) -> Void
    /// How far the window's own controls (iPadOS 26 windowing) reach into the bar from the left.
    @State private var controls: CGFloat = 0
    let leave: () -> Void

    init(session: @autoclosure @escaping () -> BoxSession, columns: Binding<NavigationSplitViewVisibility>, open: @escaping (String, String?) -> Void, leave: @escaping () -> Void) {
        _session = StateObject(wrappedValue: session())
        _columns = columns
        self.open = open
        self.leave = leave
    }

    var body: some View {
        VStack(spacing: 0) {
            if margin == nil { bar }
            // in a strip of its own, not over the page: it stays until it is answered, and the page has a STOP button
            unreachable
            download
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .top) { offer }
        .overlay(alignment: margin == .trailing ? .trailing : .leading) { if let margin { sideButtons(margin) } }
        .background { GeometryReader { g in Color.clear.onChange(of: g.safeAreaInsets, initial: true) { _, now in insets = now } } }
        .background(Color.skyBackground)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .onAppear { session.openBox = open; session.connect(); awake() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; session.close() }
        .onChange(of: keepAwake) { awake() }
        .onChange(of: scene) { _, now in if now == .active { session.resumed(); awake() } else if now == .background { session.pause() } }
        .alert(store.box(session.boxID)?.name ?? "SkyCtl", isPresented: Binding(get: { session.question != nil }, set: { if !$0 { session.question = nil } }), presenting: session.question) { q in
            if q.asksText { TextField("", text: $session.reply).accessibilityLabel(q.text) }
            if q.cancels { Button("Cancel", role: .cancel) { q.answer(false) } }
            Button("OK") { q.answer(true) }
        } message: { Text($0.text) }
    }

    private func awake() { UIApplication.shared.isIdleTimerDisabled = keepAwake }

    private var margin: HorizontalEdge? { SideMargin.edge(leading: insets.leading, trailing: insets.trailing, short: height == .compact) }

    @ViewBuilder private var back: some View {
        if width == .compact {
            Button("Boxes", systemImage: "chevron.left", action: leave)
        } else {
            Button("Boxes", systemImage: "sidebar.left") { withAnimation { columns = columns == .detailOnly ? .all : .detailOnly } }
        }
    }

    private var more: some View {
        Menu("More", systemImage: "ellipsis") {
            // without the bar, this is where the box's name is
            Section(margin == nil ? "" : store.box(session.boxID)?.name ?? "") {
                Button("Reload", systemImage: "arrow.clockwise") { session.web?.reload() }.disabled(session.web == nil)
                Button("Connect again", systemImage: "network") { session.connect() }
                Toggle("Keep the screen on", systemImage: "sun.max", isOn: $keepAwake)
            }
        }
    }

    /// Above and below the camera, clear of the screen's round corners.
    private func sideButtons(_ edge: HorizontalEdge) -> some View {
        let inset = edge == .leading ? insets.leading : insets.trailing
        return VStack { back; Spacer(); more }
            .labelStyle(BarIcon())
            .padding(.top, max(0, SideMargin.corner - insets.top)).padding(.bottom, max(0, SideMargin.corner - insets.bottom))
            .frame(width: inset)
            .offset(x: edge == .leading ? -inset : inset)
    }

    private var bar: some View {
        HStack(spacing: 8) {
            back
            Text(store.box(session.boxID)?.name ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
            if case .open(let a) = session.phase { Text(a.kind.label).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            more
        }
        .labelStyle(BarIcon())
        .padding(.leading, 6 + controls).padding(.trailing, 6)
        .frame(height: height == .compact ? 32 : 40)
        // the system keeps its own bars clear of the window's close, minimise and resize buttons; this bar is ours, so it asks for the same room
        .background { WindowControlsProbe(inset: $controls) }
    }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .connecting: ProgressView("Connecting…")
        case .open: if let web = session.web { WebPage(web: web).ignoresSafeArea(.container, edges: margin == nil ? [.bottom, .horizontal] : .all).id(ObjectIdentifier(web)) }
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

    /// A banner, so that the page keeps its height. It covers the bar and the page's own header and nothing under them: the picture may have the pad with its STOP.
    /// It goes away by itself, and is then asked again another time; "No" is kept.
    @ViewBuilder private var offer: some View {
        if let o = session.offer {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: margin == nil ? 4 : 0) {
                    Text(BoxAddress.kind(of: o.url) == .tailscale ? "Remember its Tailscale address too?" : "Remember its Secure address too?").font(.subheadline).lineLimit(margin == nil ? 2 : 1).minimumScaleFactor(0.8)
                    Text(o.url.host() ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("No") { session.decline(o) }
                Button("Remember") { session.remember(o) }.buttonStyle(.borderedProminent)
            }
            .controlSize(margin == nil ? .regular : .small)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, 14).padding(.vertical, margin == nil ? 6 : 3).frame(maxWidth: margin == nil ? 480 : 620)
            .background(.regularMaterial, in: .rect(cornerRadius: 14)).padding(.horizontal, 8).padding(.top, 2)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: o.id) {
                // somebody who listens to the screen needs the time it takes
                guard !UIAccessibility.isVoiceOverRunning, (try? await Task.sleep(for: .seconds(12))) != nil else { return }
                withAnimation { session.offer = nil }
            }
        }
    }

    /// The relay could not reach the box. A strip, like the downloads, so the page keeps its place; it goes by itself when the box answers.
    @ViewBuilder private var unreachable: some View {
        if session.boxDown {
            card {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                Text("\(store.box(session.boxID)?.name ?? "The box") is not answering. Trying again…").font(.subheadline).lineLimit(2)
                Spacer()
                Button("Retry") { session.retry() }
            }.accessibilityElement(children: .combine)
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

/// The empty strip beside the camera of an iPhone on its side: SkyCtl's page keeps clear of it on both sides, so two buttons there cost the page nothing.
enum SideMargin {
    /// A button's width: the strip of every iPhone without a Home button is wider.
    static let least: CGFloat = 44
    /// Wider than any such strip: iOS counts the list of boxes, when it is open, as a margin of the page.
    static let most: CGFloat = 120
    /// How far down the edge the round corner of the screen reaches, for a button of that width.
    static let corner: CGFloat = 36
    /// The side for the buttons, or nil where the bar stays: a screen that is not low, or that has no such strip.
    static func edge(leading: CGFloat, trailing: CGFloat, short: Bool) -> HorizontalEdge? {
        guard short else { return nil }
        // beside the list of boxes only the far side is at the screen's edge
        return (least...most).contains(leading) ? .leading : (least...most).contains(trailing) ? .trailing : nil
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

/// Reports how much of the leading edge of the view the window controls of an iPad window cover (0 in full screen, on an iPhone, and before iPadOS 26).
private struct WindowControlsProbe: UIViewRepresentable {
    @Binding var inset: CGFloat
    final class Probe: UIView {
        var report: (CGFloat) -> Void = { _ in }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard #available(iOS 26.0, *) else { return }
            let frame = layoutGuide(for: .margins(cornerAdaptation: .horizontal)).layoutFrame
            let covered = max(0, frame.minX)
            // the guide also keeps clear of the rounded corners; only the window controls are more than the corner's margin
            DispatchQueue.main.async { [report] in report(covered) }
        }
    }
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; v.report = { [self] in if inset != $0 { inset = $0 } }; return v }
    func updateUIView(_ v: Probe, context: Context) { v.report = { [self] in if inset != $0 { inset = $0 } } }
}
