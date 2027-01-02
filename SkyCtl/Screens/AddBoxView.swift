import AVFoundation
import SwiftUI

struct AddRequest: Identifiable { let id = UUID(); var text = ""; /// connect without another tap
    var now = false }

struct AddBoxView: View {
    @EnvironmentObject private var store: BoxStore
    @Environment(\.dismiss) private var dismiss
    let request: AddRequest
    /// the box, and the pairing code of a scanned QR code
    let added: (String, String?) -> Void
    @State private var text = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            Form {
                Section { Button("Scan a QR code", systemImage: "qrcode.viewfinder") { scan() } } footer: {
                    Text("In SkyCtl on another device: Settings, Security, to pair this one; or Settings, Remote access, for the Tailscale address.")
                }
                Section {
                    TextField("skyctl.local", text: $text).accessibilityLabel("Box address").keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).onSubmit { add() }
                    Button { add() } label: { HStack { Text("Connect"); Spacer(); if busy { ProgressView() } } }.disabled(busy || text.isEmpty)
                } header: { Text("Or type its address") } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        Text("A name, an IP address, or a Tailscale name ending in .ts.net. For Tailscale, the Tailscale app on this device has to be connected.")
                    }
                }
            }
            .navigationTitle("Add a box").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .fullScreenCover(isPresented: $scanning) { ScannerView { code in scanning = false; if let code { text = code; add() } } }
            .onAppear { if text.isEmpty { text = request.text; if request.now { add() } } }
        }
    }

    private func scan() {
        Task {
            if AVCaptureDevice.default(for: .video) == nil { problem = String(localized: "This device has no camera to scan with."); return }
            if await AVCaptureDevice.requestAccess(for: .video) { scanning = true } else { problem = String(localized: "SkyCtl may not use the camera: allow it in Settings, or type the address.") }
        }
    }

    private func add() {
        guard !busy else { return }
        guard let address = BoxAddress.parse(text) else { problem = String(localized: "This is not the address of a box. Plain http works on a local network only."); return }
        // the secret of a scanned code does not stay on the screen
        text = address.base.absoluteString
        busy = true
        problem = nil
        Task {
            let result = await Connector.connect(address.candidates, expecting: nil)
            busy = false
            guard let found = result.found else { problem = result.failures.last?.reason ?? String(localized: "No answer."); return }
            store.remember(found.hello, at: found.url)
            dismiss()
            added(found.hello.box_id, address.pairing)
        }
    }
}

/// The camera, looking for a QR code. AVFoundation and not VisionKit: that one leaves out the older iPads that run iPadOS 17.
struct ScannerView: View {
    let done: (String?) -> Void
    @State private var torch = false
    var body: some View {
        CameraView(found: done).ignoresSafeArea()
            .overlay(alignment: .top) { Text("Point at the QR code in SkyCtl").padding(10).background(.black.opacity(0.6), in: .capsule).padding() }
            .overlay(alignment: .bottom) { Button("Cancel") { done(nil) }.buttonStyle(.borderedProminent).padding(30) }
            .overlay(alignment: .bottomTrailing) {
                // a printed code by a telescope at night
                if Torch.exists { Button { torch.toggle(); Torch.set(torch) } label: { Label(torch ? LocalizedStringKey("Torch off") : LocalizedStringKey("Torch on"), systemImage: torch ? "flashlight.on.fill" : "flashlight.off.fill") }.labelStyle(.iconOnly).font(.title2).buttonStyle(.borderedProminent).tint(.gray).padding(30) }
            }
            .onDisappear { Torch.set(false) }
    }
}

/// The camera's light, for a code that is not on a screen.
private enum Torch {
    static var exists: Bool { AVCaptureDevice.default(for: .video)?.hasTorch ?? false }
    static func set(_ on: Bool) {
        guard let d = AVCaptureDevice.default(for: .video), d.hasTorch, (try? d.lockForConfiguration()) != nil else { return }
        d.torchMode = on ? .on : .off
        d.unlockForConfiguration()
    }
}

private struct CameraView: UIViewRepresentable {
    let found: (String?) -> Void
    func makeUIView(context: Context) -> Preview { Preview(found: found) }
    func updateUIView(_ v: Preview, context: Context) {}
    static func dismantleUIView(_ v: Preview, coordinator: ()) { v.stop() }

    final class Preview: UIView, AVCaptureMetadataOutputObjectsDelegate {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private let session = AVCaptureSession(), queue = DispatchQueue(label: "skyctl.camera")
        private var found: ((String?) -> Void)?
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var watch: NSKeyValueObservation?

        init(found: @escaping (String?) -> Void) {
            self.found = found
            super.init(frame: .zero)
            let preview = layer as! AVCaptureVideoPreviewLayer
            preview.session = session
            preview.videoGravity = .resizeAspectFill
            let output = AVCaptureMetadataOutput()
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input), session.canAddOutput(output) else { return }
            session.addInput(input)
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            let r = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
            rotation = r
            watch = r.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { r, _ in
                MainActor.assumeIsolated { let a = r.videoRotationAngleForHorizonLevelPreview; if let c = preview.connection, c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a } }
            }
            queue.async { [session] in session.startRunning() }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        func stop() { queue.async { [session] in session.stopRunning() } }

        func metadataOutput(_ o: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from c: AVCaptureConnection) {
            // a code that is not a box's address is passed over
            guard let text = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first(where: { BoxAddress.parse($0) != nil }) else { return }
            found?(text)
            found = nil
        }
    }
}
