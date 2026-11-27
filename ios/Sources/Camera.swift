import AVFoundation
import Photos
import SwiftUI
import UIKit

/// The camera itself: the phone's real capture pipeline, so photos are full-resolution stills with
/// Apple's processing, and zoom moves between the actual lenses.
final class Camera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {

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
    @Published var zoom: CGFloat = 1
    @Published var saved = 0
    @Published var lastThumb: UIImage?
    @Published var lastSize = ""

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "plumb.camera")
    private let photoOutput = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?

    // MARK: start and stop

    func start() {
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
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func report(_ text: String, denied: Bool = false) {
        DispatchQueue.main.async {
            self.status = text
            if denied { self.denied = true }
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
        if let tele = switches.last, tele > main * 2.2 {
            let shown = tele / main
            let text = shown == shown.rounded() ? String(Int(shown)) : String(format: "%.1f", Double(shown))
            stops.append(ZoomStop(label: text, factor: tele, shown: shown))
        }
        stops = stops.filter { $0.factor <= top }

        setFactor(main, ramp: false)
        session.startRunning()
        DispatchQueue.main.async {
            self.zoomStops = stops
            self.zoom = 1
            self.ready = true
            self.status = ""
        }
    }

    // MARK: zoom

    func setZoom(_ stop: ZoomStop) {
        zoom = stop.shown
        queue.async { self.setFactor(stop.factor, ramp: true) }
    }

    private func setFactor(_ factor: CGFloat, ramp: Bool) {
        guard let d = device else { return }
        do {
            try d.lockForConfiguration()
            let v = max(d.minAvailableVideoZoomFactor, min(factor, d.maxAvailableVideoZoomFactor))
            if ramp {
                d.ramp(toVideoZoomFactor: v, withRate: 8)
            } else {
                d.videoZoomFactor = v
            }
            d.unlockForConfiguration()
        } catch {
            // the camera is busy; the zoom stays where it is
        }
    }

    // MARK: capture

    func capture() {
        guard ready, !busy else { return }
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
            if let c = self.photoOutput.connection(with: .video) {
                if #available(iOS 17.0, *) {
                    if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
                } else if c.isVideoOrientationSupported {
                    c.videoOrientation = .portrait
                }
            }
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
                        self.lastSize = size
                        self.status = size.isEmpty ? "Saved to Photos" : "Saved to Photos: " + size
                    } else {
                        self.status = "That photo did not save."
                    }
                }
            })
        }
    }
}

/// The live picture from the camera.
struct PreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    final class Backing: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Backing {
        let v = Backing()
        v.backgroundColor = .black
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: Backing, context: Context) {}
}
