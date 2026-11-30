import AVFoundation
import Photos
import SwiftUI
import UIKit

/// The camera itself: the phone's real capture pipeline, so photos are full-resolution stills with
/// Apple's processing, and zoom moves between the actual lenses. It also hands live frames to the analyzer.
final class Camera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {

    struct ZoomStop: Identifiable, Hashable {
        let id = UUID()
        let label: String       // what the button says: ".5", "1", "2", "5"
        let factor: CGFloat     // the device's own zoom factor for that view
        let shown: CGFloat      // the same as a multiple of the main lens
    }

    @Published var status = "Starting the camera"
    @Published var ready = false
    @Published var denied = false
    @Published var busy = false
    @Published var zoomStops: [ZoomStop] = []
    @Published var zoom: CGFloat = 1          // the stop the user chose
    @Published var zoomShown: CGFloat = 1     // where the lens is now, as a multiple of the main lens
    @Published var saved = 0
    @Published var lastThumb: UIImage?
    @Published var hasTorch = false
    @Published var torchOn = false
    @Published var demoFrame: UIImage?

    let session = AVCaptureSession()
    let analyzer = Analyzer()
    /// The reference photos a frame is compared against.
    let taste = Taste()
    private var lastScene: CFTimeInterval = 0
    /// Called on the main thread with what was found in the latest frame.
    var onDetections: ((Detections) -> Void)?
    /// Called with each photo as it is taken, so the editor can have it.
    var onPhoto: ((Data) -> Void)?
    weak var previewLayer: AVCaptureVideoPreviewLayer?
    /// Above zero there is no camera (the simulator): a drawn scene stands in so the coach can be checked.
    let demo: Int

    private let queue = DispatchQueue(label: "plumb.camera")
    private let videoQueue = DispatchQueue(label: "plumb.video")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var lastAnalysis: CFTimeInterval = 0
    private var demoTimer: Timer?
    private var demoZoom: CGFloat = 1
    private var demoBusy = false

    // Zoom bookkeeping, main thread only. Factors are the device's own numbers.
    private var mainFactor: CGFloat = 1
    private var baseFactor: CGFloat = 1
    private var capFactor: CGFloat = 1
    private var targetFactor: CGFloat = 1

    override init() {
        var d = UserDefaults.standard.integer(forKey: "demo")
        #if targetEnvironment(simulator)
        if d == 0 { d = 1 }
        #endif
        demo = d
        super.init()
    }

    // MARK: start and stop

    func start() {
        if demo > 0 { startDemo(); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            queue.async { self.configure() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                if ok {
                    self.queue.async { self.configure() }
                } else {
                    self.report("Camera access is off. Turn it on in Settings, Plumb.", denied: true)
                }
            }
        default:
            report("Camera access is off. Turn it on in Settings, Plumb.", denied: true)
        }
    }

    func stop() {
        if demo > 0 { return }
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
        DispatchQueue.main.async { self.torchOn = false }
    }

    private func report(_ text: String, denied: Bool = false) {
        DispatchQueue.main.async {
            self.status = text
            if denied { self.denied = true }
        }
    }

    private func upright(_ c: AVCaptureConnection?) {
        guard let c = c else { return }
        if #available(iOS 17.0, *) {
            if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
        } else if c.isVideoOrientationSupported {
            c.videoOrientation = .portrait
        }
    }

    private func configure() {
        if device != nil {
            if !session.isRunning { session.startRunning() }
            return
        }
        // Prefer the virtual camera that spans every lens on the back, so zoom switches lenses by itself.
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back).devices
        var chosen: AVCaptureDevice?
        for t in types {
            if let d = found.first(where: { $0.deviceType == t }) { chosen = d; break }
        }
        guard let cam = chosen, let input = try? AVCaptureDeviceInput(device: cam) else {
            report("No camera found on this device.")
            return
        }

        session.beginConfiguration()
        session.sessionPreset = .photo
        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        photoOutput.maxPhotoQualityPrioritization = .quality
        var biggest: CMVideoDimensions?
        for d in cam.activeFormat.supportedMaxPhotoDimensions {
            if let b = biggest {
                if Int(d.width) * Int(d.height) > Int(b.width) * Int(b.height) { biggest = d }
            } else {
                biggest = d
            }
        }
        if let b = biggest { photoOutput.maxPhotoDimensions = b }

        // Live frames for the coach, delivered upright so what it finds lines up with the preview.
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        upright(videoOutput.connection(with: .video))
        session.commitConfiguration()
        device = cam

        // Zoom stops. On a virtual camera with an ultra-wide lens, the device's factor 1 is the
        // ultra-wide view and the first switch-over factor is the main lens, which people call 1x.
        let switches = cam.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
        let hasUltraWide = cam.constituentDevices.first?.deviceType == .builtInUltraWideCamera
        let main: CGFloat = hasUltraWide ? (switches.first ?? 1) : 1
        let top = min(cam.activeFormat.videoMaxZoomFactor, cam.maxAvailableVideoZoomFactor)
        var stops: [ZoomStop] = []
        if hasUltraWide { stops.append(ZoomStop(label: ".5", factor: cam.minAvailableVideoZoomFactor, shown: 0.5)) }
        stops.append(ZoomStop(label: "1", factor: main, shown: 1))
        stops.append(ZoomStop(label: "2", factor: main * 2, shown: 2))
        var teleShown: CGFloat = 3
        if let tele = switches.last, tele > main * 2.2 {
            let shown = tele / main
            teleShown = max(teleShown, shown)
            let text = shown == shown.rounded() ? String(Int(shown)) : String(format: "%.1f", Double(shown))
            stops.append(ZoomStop(label: text, factor: tele, shown: shown))
        }
        stops = stops.filter { $0.factor <= top }
        // Auto zoom may go a little past the longest lens, but not into mush.
        let cap = min(top, main * min(teleShown * 1.5, 8))
        let torch = cam.hasTorch

        setFactor(main, rate: 0)
        session.startRunning()
        DispatchQueue.main.async {
            self.mainFactor = main
            self.baseFactor = main
            self.targetFactor = main
            self.capFactor = cap
            self.zoomStops = stops
            self.zoom = 1
            self.zoomShown = 1
            self.hasTorch = torch
            self.ready = true
            self.status = ""
        }
    }

    // MARK: live frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastAnalysis >= 0.08, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now
        var found = analyzer.analyze(buffer: buffer)
        if now - lastScene >= 1.0 {
            lastScene = now
            if let scene = analyzer.describe(buffer: buffer) {
                found.similar = taste.nearest(scene.print)
                found.scenes = scene.labels.map { $0.name }
            }
        }
        if let d = device {
            found.zoom = d.videoZoomFactor
            found.ramping = d.isRampingVideoZoom
        }
        DispatchQueue.main.async { self.onDetections?(found) }
    }

    // MARK: zoom

    /// The user picked a lens. Auto zoom works from here and comes back to here.
    func setZoom(_ stop: ZoomStop) {
        zoom = stop.shown
        baseFactor = stop.factor
        move(to: stop.factor, rate: 8)
    }

    /// Where the lens is heading, the lens the user chose, and how far auto zoom may go.
    /// These are the device's own numbers, the same ones each frame is tagged with.
    var zoomState: (current: CGFloat, base: CGFloat, cap: CGFloat) { (targetFactor, baseFactor, capFactor) }

    /// Auto zoom: glide to this zoom, never wider than the chosen lens.
    func autoZoom(to factor: CGFloat) {
        let t = min(max(factor, baseFactor), max(baseFactor, capFactor))
        if abs(t - targetFactor) / targetFactor < 0.03 { return }
        move(to: t, rate: 2)
    }

    func zoomToBase() {
        if zoomedIn { move(to: baseFactor, rate: 3) }
    }

    var zoomedIn: Bool { targetFactor > baseFactor * 1.02 }

    private func move(to factor: CGFloat, rate: Float) {
        targetFactor = factor
        zoomShown = factor / mainFactor
        if demo > 0 { return }
        queue.async { self.setFactor(factor, rate: rate) }
    }

    private func setFactor(_ factor: CGFloat, rate: Float) {
        guard let d = device else { return }
        do {
            try d.lockForConfiguration()
            let v = max(d.minAvailableVideoZoomFactor, min(factor, d.maxAvailableVideoZoomFactor))
            if rate > 0 {
                d.ramp(toVideoZoomFactor: v, withRate: rate)
            } else {
                d.videoZoomFactor = v
            }
            d.unlockForConfiguration()
        } catch {
            // the camera is busy; the zoom stays where it is
        }
    }

    // MARK: focus and torch

    /// Focus and expose for a point the user tapped in the preview.
    func focus(atLayerPoint p: CGPoint) {
        guard demo == 0, let layer = previewLayer else { return }
        let point = layer.captureDevicePointConverted(fromLayerPoint: p)
        queue.async {
            guard let d = self.device else { return }
            do {
                try d.lockForConfiguration()
                if d.isFocusPointOfInterestSupported {
                    d.focusPointOfInterest = point
                    if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                }
                if d.isExposurePointOfInterestSupported {
                    d.exposurePointOfInterest = point
                    if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                }
                d.unlockForConfiguration()
            } catch {
                // the camera is busy; focus stays automatic
            }
        }
    }

    func setTorch(_ on: Bool) {
        torchOn = on
        if demo > 0 { return }
        queue.async {
            guard let d = self.device, d.hasTorch else { return }
            do {
                try d.lockForConfiguration()
                d.torchMode = on ? .on : .off
                d.unlockForConfiguration()
            } catch {
                // the camera is busy; the torch stays as it was
            }
        }
    }

    // MARK: capture

    func capture() {
        guard ready, !busy else { return }
        if demo > 0 {
            status = "No camera here: this is the demo scene"
            return
        }
        busy = true
        queue.async {
            let settings: AVCapturePhotoSettings
            if self.photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            } else {
                settings = AVCapturePhotoSettings()
            }
            settings.photoQualityPrioritization = .quality
            settings.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
            self.upright(self.photoOutput.connection(with: .video))
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else {
            DispatchQueue.main.async {
                self.busy = false
                self.status = "That photo did not come out. Try again."
            }
            return
        }
        onPhoto?(data)
        let full = UIImage(data: data)
        let thumb = full?.preparingThumbnail(of: CGSize(width: 160, height: 160))
        var size = ""
        if let cg = full?.cgImage {
            let w = max(cg.width, cg.height), h = min(cg.width, cg.height)
            size = "\(w) x \(h), \(String(format: "%.1f", Double(w * h) / 1_000_000)) MP"
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { auth in
            guard auth == .authorized || auth == .limited else {
                DispatchQueue.main.async {
                    self.busy = false
                    self.status = "Allow Photos in Settings, Plumb, to save."
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }, completionHandler: { ok, _ in
                DispatchQueue.main.async {
                    self.busy = false
                    if ok {
                        self.saved += 1
                        self.lastThumb = thumb
                        let text = size.isEmpty ? "Saved to Photos" : "Saved to Photos: " + size
                        self.status = text
                        // the line under the advice goes back to the coach's tips after a moment
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if self.status == text { self.status = "" } }
                    } else {
                        self.status = "That photo did not save."
                    }
                }
            })
        }
    }

    // MARK: demo scene

    private func startDemo() {
        guard demoTimer == nil else { return }
        mainFactor = 1
        baseFactor = 1
        targetFactor = 1
        capFactor = 4.5
        zoomStops = [ZoomStop(label: ".5", factor: 0.5, shown: 0.5), ZoomStop(label: "1", factor: 1, shown: 1), ZoomStop(label: "2", factor: 2, shown: 2)]
        zoom = 1
        hasTorch = true
        ready = true
        status = ""
        demoTick()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.demoTick() }
    }

    private func demoTick() {
        if demoBusy { return }
        demoBusy = true
        // The drawn scene zooms a step at a time, like a lens gliding, so following and auto zoom are exercised properly.
        if demoZoom < targetFactor { demoZoom = min(targetFactor, demoZoom * 1.1) } else if demoZoom > targetFactor { demoZoom = max(targetFactor, demoZoom / 1.1) }
        let z = demoZoom
        let moving = demoZoom != targetFactor
        let scene = demo
        videoQueue.async {
            let made = DemoScene.render(scene: scene, zoom: z)
            var found = Detections()
            if let cg = made.image.cgImage {
                found = self.analyzer.analyze(image: cg)
                let now = CACurrentMediaTime()
                if now - self.lastScene >= 1.0 {
                    self.lastScene = now
                    if let scene = self.analyzer.describe(image: cg) {
                        let near = self.taste.nearest(scene.print)
                        found.similar = near
                        found.scenes = scene.labels.map { $0.name }
                        // demo only: show that the search ran and what it found
                        if found.note.isEmpty {
                            found.note = String(format: "similar photos: best %.2f, 20th %.2f; scene %@", near.first?.similarity ?? 0, near.count > 19 ? near[19].similarity : 0, scene.labels.first?.name ?? "?")
                        }
                    } else if found.note.isEmpty {
                        found.note = "no fingerprint on this machine"
                    }
                }
            }
            if let f = made.face { found.faces = [f] }
            // Demo only: stand-in similar photos, so the path from them to the coaching can be seen without a real scene.
            if UserDefaults.standard.bool(forKey: "demoSimilar") {
                let face = made.face != nil
                found.similar = (0..<30).map { i in
                    let box = face ? CGRect(x: 0.4, y: 0.28, width: 0.2, height: 0.21) : CGRect(x: 0.2, y: 0.25, width: 0.6, height: 0.5)
                    return Neighbour(photo: RefPhoto(kind: face ? 0 : 3, box: box, anchor: CGPoint(x: 0.5, y: face ? 0.37 : 0.5)), similarity: 0.8, own: i < 5)
                }
                found.note = "demo: 30 stand-in similar photos"
            }
            found.zoom = z
            found.ramping = moving
            DispatchQueue.main.async {
                self.demoBusy = false
                self.demoFrame = made.image
                if !found.note.isEmpty { self.status = found.note }
                self.onDetections?(found)
            }
        }
    }
}

/// A drawn scene that stands in for the camera where there is none, so the coach, the overlay and auto
/// zoom can be seen working. Scene 1 is an object for the vision models to find; scene 2 is a figure
/// whose face box is supplied directly, since a drawing is not a face to the detector.
enum DemoScene {
    static func render(scene: Int, zoom: CGFloat) -> (image: UIImage, face: CGRect?) {
        let size = CGSize(width: 540, height: 720)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let w = size.width, h = size.height
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let g = ctx.cgContext
            g.translateBy(x: w / 2, y: h / 2)
            g.scaleBy(x: zoom, y: zoom)
            g.translateBy(x: -w / 2, y: -h / 2)
            let far = CGRect(x: -w, y: -h, width: w * 3, height: h * 3)

            UIColor(red: 0.17, green: 0.22, blue: 0.25, alpha: 1).setFill()
            g.fill(far)
            UIColor(red: 0.23, green: 0.19, blue: 0.16, alpha: 1).setFill()
            g.fill(CGRect(x: -w, y: h * 0.72, width: w * 3, height: h * 2))

            if scene == 2 {
                UIColor(red: 0.21, green: 0.31, blue: 0.42, alpha: 1).setFill()
                g.fillEllipse(in: CGRect(x: w * 0.16, y: h * 0.44, width: w * 0.36, height: h * 0.9))
                UIColor(red: 0.74, green: 0.60, blue: 0.48, alpha: 1).setFill()
                g.fill(CGRect(x: w * 0.315, y: h * 0.40, width: w * 0.05, height: h * 0.06))
                g.fillEllipse(in: CGRect(x: w * 0.265, y: h * 0.30375, width: w * 0.15, height: h * 0.1125))
            } else {
                UIColor(white: 0, alpha: 0.35).setFill()
                g.fillEllipse(in: CGRect(x: w * 0.575, y: h * 0.655, width: w * 0.21, height: h * 0.03))
                let colors = [UIColor(red: 1.0, green: 0.72, blue: 0.35, alpha: 1).cgColor, UIColor(red: 0.86, green: 0.30, blue: 0.10, alpha: 1).cgColor] as CFArray
                let c = CGPoint(x: w * 0.68, y: h * 0.60)
                let r = w * 0.09
                if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    g.saveGState()
                    g.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                    g.clip()
                    g.drawRadialGradient(grad, startCenter: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.35), startRadius: 0, endCenter: c, endRadius: r * 1.2, options: [.drawsAfterEndLocation])
                    g.restoreGState()
                }
            }
        }
        var face: CGRect?
        if scene == 2 {
            let f = CGRect(x: 0.265, y: 0.30375, width: 0.15, height: 0.1125)
            face = CGRect(x: 0.5 + (f.minX - 0.5) * zoom, y: 0.5 + (f.minY - 0.5) * zoom, width: f.width * zoom, height: f.height * zoom)
        }
        return (image, face)
    }
}

/// The live picture from the camera.
struct PreviewView: UIViewRepresentable {
    let camera: Camera

    final class Backing: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Backing {
        let v = Backing()
        v.backgroundColor = .black
        v.previewLayer.session = camera.session
        v.previewLayer.videoGravity = .resizeAspectFill
        camera.previewLayer = v.previewLayer
        return v
    }

    func updateUIView(_ uiView: Backing, context: Context) {}
}
