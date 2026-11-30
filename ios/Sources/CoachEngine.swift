import CoreMotion
import SwiftUI
import UIKit

/// Turns what the detectors find into what the screen shows and what the camera does:
/// the subject, the advice, the level, auto zoom, the timer and auto shutter. Main thread only.
final class CoachEngine: ObservableObject {
    @Published var subject: Subject?
    @Published var advice = Advice()
    @Published var locked = false
    @Published var tapped = false
    @Published var tiltDeg: Double?
    @Published var count = 0
    /// The framing being aimed for, and one thing about the camera's angle, if there is one.
    @Published var plan: IdealShot?
    @Published var tip = ""

    @Published var guide: GuideKind = .thirds { didSet { UserDefaults.standard.set(guide.rawValue, forKey: "guide") } }
    @Published var timerSeconds = 0 { didSet { UserDefaults.standard.set(timerSeconds, forKey: "timerSeconds") } }
    @Published var autoZoom = true { didSet { UserDefaults.standard.set(autoZoom, forKey: "autoZoom"); if !autoZoom { camera?.zoomToBase() } } }
    @Published var autoShutter = false { didSet { UserDefaults.standard.set(autoShutter, forKey: "autoShutter") } }
    @Published var showLevel = true { didSet { UserDefaults.standard.set(showLevel, forKey: "showLevel") } }

    private weak var camera: Camera?
    private let motion = CMMotionManager()
    private var lock = LockTracker()
    private var shutter = AutoShutter()
    private var countTimer: Timer?
    private var tapAt: CFTimeInterval = 0
    private var zoomer = AutoZoom()
    private var lostAt: CFTimeInterval?
    private var lastAnchor: CGPoint?
    private var similar: [Neighbour] = []
    private var scenes: [String] = []
    private var pitchDeg: Double?
    private var planKind: SubjectKind?

    init() {
        let d = UserDefaults.standard
        if let g = d.string(forKey: "guide"), let k = GuideKind(rawValue: g) { guide = k }
        if [0, 3, 10].contains(d.integer(forKey: "timerSeconds")) { timerSeconds = d.integer(forKey: "timerSeconds") }
        if d.object(forKey: "autoZoom") != nil { autoZoom = d.bool(forKey: "autoZoom") }
        if d.object(forKey: "autoShutter") != nil { autoShutter = d.bool(forKey: "autoShutter") }
        if d.object(forKey: "showLevel") != nil { showLevel = d.bool(forKey: "showLevel") }
    }

    func attach(_ cam: Camera) {
        camera = cam
        cam.onDetections = { [weak self] found in self?.update(found) }
        if cam.demo > 0 { tiltDeg = 0.6; pitchDeg = 4 }
    }

    // MARK: level

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 15.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self = self, let g = m?.gravity else { return }
            // Pointing at the floor or the sky there is no horizon to level against.
            // How far the camera points below level: 0 held upright, 90 looking straight down.
            let pitch = asin(max(-1, min(1, -g.z))) * 180 / Double.pi
            self.pitchDeg = (self.pitchDeg ?? pitch) + (pitch - (self.pitchDeg ?? pitch)) * 0.3
            if abs(g.z) > 0.9 {
                if self.tiltDeg != nil { self.tiltDeg = nil }
                return
            }
            // Clockwise lean of the phone, in degrees, as you look at the screen.
            let deg = atan2(g.x, -g.y) * 180 / Double.pi
            let prev = self.tiltDeg ?? deg
            let next = prev + (deg - prev) * 0.3
            if self.tiltDeg == nil || abs(next - prev) > 0.05 { self.tiltDeg = next }
        }
    }

    func stop() {
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
        stopCount()
    }

    // MARK: each frame

    func update(_ found: Detections) {
        let now = CACurrentMediaTime()
        if tapped, found.tracked == nil, now - tapAt > 0.8 { tapped = false }

        let raw = Coach.pick(found, near: subject?.centre)
        var s = raw
        if let n = s, let o = subject, n.kind == o.kind, Coach.dist(n.centre, o.centre) < 0.18 {
            s = Coach.blend(o, n, 0.45)
        }
        let moved: CGFloat
        if let a = s?.anchor, let l = lastAnchor { moved = Coach.dist(a, l) } else { moved = 1 }
        lastAnchor = s?.anchor
        subject = s

        if let near = found.similar { similar = near }
        if let names = found.scenes { scenes = names }

        let held = lock.step(now: now, subject: s)
        let isLocked = s != nil && held >= (tapped ? 0.35 : 0.7)
        if isLocked != locked { locked = isLocked }

        var next = Advice()
        var shot: IdealShot?
        if let s = s, let cam = camera {
            // While auto zoom is closed in, the plan made at the chosen lens stands: a tighter view looks
            // like tighter photos, and following that would never settle.
            if let p = plan, cam.zoomedIn, autoZoom, planKind == s.kind { shot = p } else { shot = Ideal.plan(for: s, near: similar) }
            planKind = s.kind
            let z = cam.zoomState
            let ideal = shot ?? Ideal.convention(for: s)
            next = Coach.guide(s, ideal: ideal, guide: guide, wasAligned: advice.aligned,
                               zoomIn: autoZoom && z.current < z.cap * 0.97, zoomOut: autoZoom && z.current > z.base * 1.03)
            if showLevel, let t = tiltDeg, abs(t) > 2, next.state != .cut {
                next.primary = (t > 0 ? "Rotate left " : "Rotate right ") + "\(Int(abs(t).rounded()))°"
                if next.state == .aligned { next.state = .move }
            }
        }
        if next.aligned, !advice.aligned { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        if next != advice { advice = next }
        if shot != plan { plan = shot }
        let word = Ideal.tip(kind: s?.kind, box: s?.box, scenes: scenes, pitchDown: pitchDeg)
        if word != tip { tip = word }

        if autoZoom, let cam = camera {
            if s != nil {
                lostAt = nil
                let z = cam.zoomState
                if let to = zoomer.step(now: now, subject: isLocked ? raw : nil, frameZoom: found.zoom, ramping: found.ramping,
                                        current: z.current, base: z.base, cap: z.cap, want: guide == .centre || guide == .diagonal ? nil : shot?.size) {
                    cam.autoZoom(to: to)
                }
            } else if let l = lostAt {
                if now - l > 1.2 { cam.zoomToBase() }
            } else {
                lostAt = now
            }
        }

        if autoShutter, count == 0, let cam = camera, cam.ready, !cam.busy {
            if shutter.step(now: now, present: s != nil, aligned: next.aligned, moved: moved) { startCount(2, step: 0.65) }
        }
    }

    // MARK: choosing by hand

    /// The user tapped a spot in the frame: follow whatever is there.
    func tap(at p: CGPoint) {
        var box = CGRect(x: p.x - 0.1, y: p.y - 0.075, width: 0.2, height: 0.15)
        if let s = subject, s.kind == .face || s.kind == .body || s.kind == .animal, s.box.contains(p), Coach.area(s.box) < 0.5 { box = s.box }
        camera?.analyzer.track(Coach.clip(box))
        tapped = true
        tapAt = CACurrentMediaTime()
        lock.reset()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func clearTap() {
        camera?.analyzer.stopTracking()
        tapped = false
        lock.reset()
    }

    // MARK: shutter and timer

    func pressShutter() {
        if count > 0 { stopCount(); return }
        if timerSeconds > 0 { startCount(timerSeconds, step: 1) } else { camera?.capture() }
    }

    private func startCount(_ n: Int, step: TimeInterval) {
        countTimer?.invalidate()
        count = n
        countTimer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            self.count -= 1
            if self.count <= 0 {
                t.invalidate()
                self.countTimer = nil
                self.count = 0
                self.camera?.capture()
            }
        }
    }

    private func stopCount() {
        countTimer?.invalidate()
        countTimer = nil
        if count != 0 { count = 0 }
    }
}
