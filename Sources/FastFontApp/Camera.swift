@preconcurrency import AVFoundation
import AppKit
import SwiftUI

/// The cameras of this Mac, and the iPhone if it is near.
@MainActor @Observable
final class Camera: NSObject {
    enum State { case starting, running, denied, none }
    private(set) var state = State.starting
    private(set) var devices: [AVCaptureDevice] = []
    private(set) var device: AVCaptureDevice?
    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCapturePhotoOutput()
    @ObservationIgnored private let queue = DispatchQueue(label: "ch.fastfont.camera")
    @ObservationIgnored private var taken: ((CGImage?) -> Void)?
    @ObservationIgnored private var watch: NSKeyValueObservation?
    @ObservationIgnored private let search = AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera, .builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)

    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
        // The iPhone comes and goes while the window is open.
        watch = search.observe(\.devices, options: [.new]) { _, _ in Task { @MainActor [weak self] in self?.look() } }
        look()
    }
    private func look() {
        devices = search.devices
        if device == nil || !devices.contains(device!) {
            let last = Place.defaults.string(forKey: "camera")
            // A phone has by far the better camera for this.
            if let best = devices.first(where: { $0.uniqueID == last }) ?? devices.first(where: \.isContinuityCamera) ?? devices.first { use(best) } else { device = nil; state = .none }
        }
    }
    func use(_ new: AVCaptureDevice) {
        device = new; Place.defaults.set(new.uniqueID, forKey: "camera")
        let session = session, output = output
        queue.async {
            guard let input = try? AVCaptureDeviceInput(device: new) else { Task { @MainActor in self.state = .none }; return }
            session.beginConfiguration()
            session.sessionPreset = .photo
            for i in session.inputs { session.removeInput(i) }
            if session.canAddInput(input) { session.addInput(input) }
            if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
            if let most = new.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width < $1.width }) { output.maxPhotoDimensions = most }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
            Task { @MainActor in self.state = .running }
        }
    }
    func stop() { watch = nil; let session = session; queue.async { if session.isRunning { session.stopRunning() } } }

    func shoot(_ done: @escaping (CGImage?) -> Void) {
        guard state == .running, taken == nil, output.connection(with: .video)?.isActive == true else { return }
        taken = done
        let s = AVCapturePhotoSettings(); s.maxPhotoDimensions = output.maxPhotoDimensions
        output.capturePhoto(with: s, delegate: self)
    }
}
extension Camera: AVCapturePhotoCaptureDelegate {
    private struct Shot: @unchecked Sendable { let image: CGImage? }
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        // Upright, whatever way the phone was held.
        let image = photo.fileDataRepresentation().flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4000] as CFDictionary)
        }
        let shot = Shot(image: image)
        Task { @MainActor in let t = self.taken; self.taken = nil; t?(shot.image) }
    }
}

/// The live picture with a button to take it.
struct CameraSheet: View {
    @MainActor @Observable final class Shown { var isOn = false }
    static let shown = Shown()
    static var isOpen: Binding<Bool> { Binding { shown.isOn } set: { shown.isOn = $0 } }

    @State private var camera = Camera()
    @State private var flash = false
    private func close() { Self.shown.isOn = false }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                switch camera.state {
                case .starting: ProgressView().controlSize(.small)
                case .running: LivePicture(session: camera.session)
                case .denied:
                    VStack(spacing: 10) { Text("FastFont may not use the camera").font(.headline); Text("Allow it in System Settings under Privacy & Security, Camera.").foregroundStyle(.secondary); Button("Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!) } }.padding(30).multilineTextAlignment(.center)
                case .none: VStack(spacing: 8) { Text("No camera found").font(.headline); Text("An iPhone shows up here when it is near, locked, and signed in to the same Apple Account.").foregroundStyle(.secondary) }.padding(30).multilineTextAlignment(.center)
                }
                if flash { Color.white.transition(.opacity) }
            }
            .environment(\.colorScheme, .dark).frame(height: 420)
            HStack(spacing: 12) {
                if camera.devices.count > 1 {
                    Picker("Camera", selection: Binding { camera.device?.uniqueID ?? "" } set: { id in if let d = camera.devices.first(where: { $0.uniqueID == id }) { camera.use(d) } }) {
                        ForEach(camera.devices, id: \.uniqueID) { d in Label(d.localizedName, systemImage: d.isContinuityCamera ? "iphone" : "web.camera").tag(d.uniqueID) }
                    }
                    .labelsHidden().fixedSize()
                } else if let d = camera.device { Text(verbatim: d.localizedName).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Take Picture", systemImage: "camera.fill", action: shoot).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(camera.state != .running)
            }
            .font(.system(size: 13)).padding(16)
        }
        .frame(width: 620).task { await camera.start() }.onDisappear { camera.stop() }
    }
    private func shoot() {
        withAnimation(.easeOut(duration: 0.08)) { flash = true }
        camera.shoot { image in
            withAnimation(.easeOut(duration: 0.2)) { flash = false }
            guard let image else { return }
            close(); FontFinder.shared.take(image)
        }
    }
}
private struct LivePicture: NSViewRepresentable {
    let session: AVCaptureSession
    final class Screen: NSView {
        let live: AVCaptureVideoPreviewLayer
        init(_ s: AVCaptureSession) { live = AVCaptureVideoPreviewLayer(session: s); super.init(frame: .zero); wantsLayer = true; live.videoGravity = .resizeAspect; layer?.addSublayer(live) }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout(); live.frame = bounds
            // Text has to be readable, so it isn't a mirror.
            if let c = live.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        }
    }
    func makeNSView(context: Context) -> Screen { Screen(session) }
    func updateNSView(_ v: Screen, context: Context) { v.needsLayout = true }
}
