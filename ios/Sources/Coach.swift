import CoreGraphics
import Foundation

// The coach's reasoning, with no camera or screen in it, so it can be tested on its own.
// Every box and point here is a fraction of the frame, measured from the top left.

enum SubjectKind: String {
    case face, body, animal, object, tapped

    var label: String {
        switch self {
        case .face: return "Face"
        case .body: return "Person"
        case .animal: return "Pet"
        case .object: return "Subject"
        case .tapped: return "Your pick"
        }
    }
}

enum GuideKind: String, CaseIterable, Identifiable {
    case thirds, golden, diagonal, centre, off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .thirds: return "Thirds"
        case .golden: return "Golden"
        case .diagonal: return "Diagonal"
        case .centre: return "Centre"
        case .off: return "Off"
        }
    }
}

/// What the detectors found in one frame.
struct Detections {
    var faces: [CGRect] = []
    var bodies: [CGRect] = []
    var animals: [CGRect] = []
    var objects: [CGRect] = []
    /// Where the thing the user tapped is now, while it is still being followed.
    var tracked: CGRect?
    /// The lens zoom this frame was taken at, and whether the lens was still moving.
    var zoom: CGFloat = 1
    var ramping = false
    /// How following the tapped subject went on this frame. Shown only in the demo scene.
    var note = ""
    /// About once a second: the well-made photos most like this frame, and what Vision calls the scene.
    var similar: [Neighbour]?
    var scenes: [String]?
}

struct Subject: Equatable {
    var kind: SubjectKind
    /// The thing itself.
    var box: CGRect
    /// What a tighter framing should show: head and shoulders for a face.
    var frameBox: CGRect
    /// What must never leave the frame while zooming.
    var keep: CGRect
    /// The point the coach places: the eye line for a face.
    var anchor: CGPoint

    var centre: CGPoint { CGPoint(x: box.midX, y: box.midY) }
}

struct Advice: Equatable {
    enum State { case none, move, aligned, cut, big, size }

    var state: State = .none
    var primary = "Tap your subject"
    var place = ""
    var target: CGPoint?
    var anchor: CGPoint?
    /// Where the subject's box should end up, and how large: the frame to fit it into.
    var ghost: CGRect?

    var aligned: Bool { state == .aligned }
}

enum Coach {
    /// How close the subject must be to its mark to count as lined up, in frame widths.
    static let tol: CGFloat = 0.05
    /// Once lined up it stays lined up until it drifts this far, so the call does not flicker.
    static let hold: CGFloat = 0.075

    static func area(_ r: CGRect) -> CGFloat { max(0, r.width) * max(0, r.height) }

    /// Distance in frame widths. The frame is three wide and four tall.
    static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, (a.y - b.y) * 4 / 3)
    }

    static func clip(_ r: CGRect) -> CGRect {
        let x0 = min(max(r.minX, 0), 1), y0 = min(max(r.minY, 0), 1)
        let x1 = min(max(r.maxX, 0), 1), y1 = min(max(r.maxY, 0), 1)
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    static func mid(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    // MARK: choosing the subject

    static func faceSubject(_ f: CGRect, bodies: [CGRect]) -> Subject {
        let c = mid(f)
        var frame = CGRect(x: f.minX - f.width * 1.1, y: f.minY - f.height * 0.6, width: f.width * 3.2, height: f.height * 3.2)
        if let b = bodies.first(where: { $0.contains(c) }) { frame = frame.union(b) }
        let keep = f.insetBy(dx: -f.width * 0.25, dy: -f.height * 0.25)
        return Subject(kind: .face, box: f, frameBox: clip(frame), keep: clip(keep),
                       anchor: CGPoint(x: f.midX, y: f.minY + f.height * 0.42))
    }

    static func plain(_ kind: SubjectKind, _ b: CGRect) -> Subject {
        if kind == .body {
            // The head is near the top of a person's box, and the box often runs out of the bottom of the frame.
            let top = CGRect(x: b.minX, y: b.minY, width: b.width, height: b.height * 0.5)
            return Subject(kind: kind, box: b, frameBox: b, keep: clip(top), anchor: CGPoint(x: b.midX, y: b.minY + b.height * 0.2))
        }
        return Subject(kind: kind, box: b, frameBox: b, keep: clip(b), anchor: mid(b))
    }

    /// The biggest box, leaning towards whatever was the subject a moment ago so the choice does not hop about.
    static func best(_ boxes: [CGRect], near: CGPoint?) -> CGRect? {
        var top: CGRect?
        var topScore: CGFloat = 0
        for b in boxes {
            var s = area(b)
            if let n = near { s *= 1 + 2 * max(0, 1 - dist(n, mid(b)) / 0.25) }
            if s > topScore { topScore = s; top = b }
        }
        return top
    }

    /// People first: a clear face wins, then a person, then a pet, then whatever draws the eye.
    static func pick(_ d: Detections, near: CGPoint?) -> Subject? {
        if let t = d.tracked {
            let c = mid(t)
            if let f = d.faces.first(where: { $0.insetBy(dx: -$0.width * 0.3, dy: -$0.height * 0.3).contains(c) }) {
                return faceSubject(f, bodies: d.bodies)
            }
            return plain(.tapped, t)
        }
        let strong = d.faces.filter { $0.height >= 0.045 }
        if let f = best(strong, near: near) { return faceSubject(f, bodies: d.bodies) }

        let bodies = d.bodies.filter { $0.height >= 0.12 }
        let animals = d.animals.filter { area($0) >= 0.01 }
        let objects = d.objects.filter { area($0) >= 0.004 && area($0) <= 0.7 }

        // A small face still wins unless something else, somewhere else, is clearly the subject.
        let weak = d.faces.filter { $0.height >= 0.025 }
        if let f = best(weak, near: near) {
            let c = mid(f)
            let owned = bodies.contains { $0.contains(c) }
            let rival = (animals + objects).contains { area($0) >= 0.05 && !$0.contains(c) }
            if owned || !rival { return faceSubject(f, bodies: d.bodies) }
        }
        if let b = best(bodies, near: near) { return plain(.body, b) }
        if let a = best(animals, near: near) { return plain(.animal, a) }
        if let o = best(objects, near: near) { return plain(.object, o) }
        return nil
    }

    static func mix(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
    }

    /// Eases from the last reading to the new one so the ring does not jitter.
    static func blend(_ o: Subject, _ n: Subject, _ t: CGFloat) -> Subject {
        Subject(kind: n.kind, box: mix(o.box, n.box, t), frameBox: mix(o.frameBox, n.frameBox, t), keep: mix(o.keep, n.keep, t),
                anchor: CGPoint(x: o.anchor.x + (n.anchor.x - o.anchor.x) * t, y: o.anchor.y + (n.anchor.y - o.anchor.y) * t))
    }

    // MARK: placing it

    static func isBig(_ s: Subject) -> Bool {
        if s.kind == .face { return s.box.height > 0.45 }
        return s.box.width > 0.7 || s.box.height > 0.75
    }

    /// The edges the subject runs into. A person running out of the bottom is normal and does not count.
    static func cutEdges(_ s: Subject) -> [String] {
        let b = s.box, e: CGFloat = 0.012
        var out: [String] = []
        if b.minX < e { out.append("left") }
        if b.maxX > 1 - e { out.append("right") }
        if b.minY < e { out.append("top") }
        if b.maxY > 1 - e, s.kind != .body { out.append("bottom") }
        return out
    }

    static func place(_ s: Subject, guide: GuideKind, wasAligned: Bool) -> Advice {
        var adv = Advice()
        let a: CGFloat = guide == .golden ? 0.382 : 1.0 / 3.0
        let person = s.kind == .face || s.kind == .body
        let big = isBig(s)
        let anchor = (big && s.kind != .face) ? s.centre : s.anchor
        var targets: [CGPoint]
        var onLabel = "On a third", offLabel = "Off the thirds"

        if big {
            targets = [CGPoint(x: 0.5, y: s.kind == .face ? 0.4 : 0.5)]
            onLabel = "Centred"; offLabel = "Fills the frame"
        } else if guide == .centre {
            targets = [CGPoint(x: 0.5, y: person ? 0.4 : 0.5)]
            onLabel = "Centred"; offLabel = "Off centre"
        } else if guide == .diagonal {
            let p1 = min(max((anchor.x + anchor.y) / 2, 0.2), 0.8)
            let p2 = min(max((anchor.x + 1 - anchor.y) / 2, 0.2), 0.8)
            targets = [CGPoint(x: p1, y: p1), CGPoint(x: p2, y: 1 - p2)]
            onLabel = "On the diagonal"; offLabel = "Off the diagonal"
        } else {
            if person {
                targets = [CGPoint(x: a, y: a), CGPoint(x: 0.5, y: a), CGPoint(x: 1 - a, y: a)]
            } else {
                targets = [CGPoint(x: a, y: a), CGPoint(x: 1 - a, y: a), CGPoint(x: a, y: 1 - a), CGPoint(x: 1 - a, y: 1 - a)]
            }
            if guide == .golden { onLabel = "On a golden line"; offLabel = "Off the golden lines" }
            if s.kind == .face { onLabel = guide == .golden ? "Eyes on the golden line" : "Eyes on the top third" }
        }

        var target = targets[0]
        for t in targets where dist(t, anchor) < dist(target, anchor) { target = t }
        adv.anchor = anchor
        adv.target = target

        let cut = cutEdges(s)
        if !big, !cut.isEmpty {
            adv.state = .cut
            adv.place = "Cut off"
            if cut.count > 1 {
                adv.primary = "Step back or zoom out"
            } else {
                switch cut[0] {
                case "left": adv.primary = "Pan left"
                case "right": adv.primary = "Pan right"
                case "top": adv.primary = "Tilt up"
                default: adv.primary = "Tilt down"
                }
            }
            return adv
        }
        if big, cut.count >= 3 {
            adv.state = .big
            adv.place = offLabel
            adv.primary = "Step back or zoom out"
            return adv
        }

        let dx = target.x - anchor.x
        let dy = (target.y - anchor.y) * 4 / 3
        if dist(target, anchor) <= (wasAligned ? hold : tol) {
            adv.state = .aligned
            adv.place = onLabel
            adv.primary = "Lined up. Shoot."
            return adv
        }
        // Turning the camera left slides everything in the frame to the right, and tilting it up slides everything down.
        var words: [String] = []
        let t = tol * 0.6
        if dx > t { words.append("pan left") } else if dx < -t { words.append("pan right") }
        if dy > t { words.append("tilt up") } else if dy < -t { words.append("tilt down") }
        let text = words.isEmpty ? "hold steady" : words.joined(separator: " and ")
        adv.state = big ? .big : .move
        adv.place = offLabel
        adv.primary = text.prefix(1).uppercased() + text.dropFirst()
        return adv
    }

    // MARK: the ideal shot

    /// Coaching towards the framing that photos like this one use: how large the subject should be, then where it sits.
    /// `zoomIn` and `zoomOut` say whether auto zoom is on and still has room that way; if it has, size is its job.
    static func guide(_ s: Subject, ideal: IdealShot, guide: GuideKind, wasAligned: Bool, zoomIn: Bool, zoomOut: Bool) -> Advice {
        // an explicit centre or diagonal guide is the user's own rule for where things go
        if guide == .centre || guide == .diagonal {
            return place(s, guide: guide, wasAligned: wasAligned)
        }
        var adv = Advice()
        let now = max(Ideal.size(of: s), 0.001)
        let ratio = ideal.size / now
        let anchor = s.anchor, target = ideal.anchor
        adv.anchor = anchor
        adv.target = target
        // the subject's box as it would be at the ideal size, with its anchor on the mark
        let fx = s.box.width > 0 ? (anchor.x - s.box.minX) / s.box.width : 0.5, fy = s.box.height > 0 ? (anchor.y - s.box.minY) / s.box.height : 0.5
        let gw = s.box.width * ratio, gh = s.box.height * ratio
        adv.ghost = CGRect(x: target.x - fx * gw, y: target.y - fy * gh, width: gw, height: gh)
        let basis = ideal.count > 0 ? "Like \(ideal.count) photos" : "Usual framing"

        let cut = cutEdges(s)
        if cut.count >= 2 || (!cut.isEmpty && ratio < 0.85) {
            adv.state = .cut
            adv.place = "Cut off"
            adv.primary = zoomOut ? "Hold on, backing off" : "Step back or zoom out"
            return adv
        }
        if cut.count == 1 {
            adv.state = .cut
            adv.place = "Cut off"
            switch cut[0] {
            case "left": adv.primary = "Pan left"
            case "right": adv.primary = "Pan right"
            case "top": adv.primary = "Tilt up"
            default: adv.primary = "Tilt down"
            }
            return adv
        }
        adv.place = basis
        if ratio >= 1.3, !zoomIn {
            adv.state = .size
            adv.primary = "Move closer"
            return adv
        }
        if ratio <= 0.77, !zoomOut {
            adv.state = .size
            adv.primary = "Step back"
            return adv
        }
        let dx = target.x - anchor.x
        let dy = (target.y - anchor.y) * 4 / 3
        if dist(target, anchor) <= (wasAligned ? hold : tol) {
            adv.state = .aligned
            adv.primary = "Lined up. Shoot."
            return adv
        }
        var words: [String] = []
        let t = tol * 0.6
        if dx > t { words.append("pan left") } else if dx < -t { words.append("pan right") }
        if dy > t { words.append("tilt up") } else if dy < -t { words.append("tilt down") }
        let text = words.isEmpty ? "hold steady" : words.joined(separator: " and ")
        adv.state = .move
        adv.primary = text.prefix(1).uppercased() + text.dropFirst()
        return adv
    }

    // MARK: auto zoom

    /// How much to zoom from where the lens is now: above 1 closes in, below 1 backs off.
    /// Zoom works about the middle of the frame, so a subject off to one side limits how far it can go.
    /// `want` is the size the subject should be; without it the usual head-and-shoulders or half-frame is used.
    static func zoomRatio(_ s: Subject, want: CGFloat? = nil, margin: CGFloat = 0.05) -> CGFloat {
        let size = max(s.frameBox.width, s.frameBox.height)
        guard size > 0.01 else { return 1 }
        var r = (s.kind == .face ? 0.62 : 0.5) / size
        if let w = want {
            let now = Ideal.size(of: s)
            if now > 0.005 { r = w / now }
        }
        func limit(_ lo: CGFloat, _ hi: CGFloat) {
            if lo < 0.5 { r = min(r, (0.5 - margin) / (0.5 - lo)) }
            if hi > 0.5 { r = min(r, (0.5 - margin) / (hi - 0.5)) }
        }
        limit(s.keep.minX, s.keep.maxX)
        limit(s.keep.minY, s.keep.maxY)
        return r
    }
}

/// How long the same subject has been held. Auto zoom waits for this before it moves.
struct LockTracker {
    private(set) var since: TimeInterval?
    private var last: CGPoint?

    mutating func step(now: TimeInterval, subject: Subject?) -> TimeInterval {
        guard let s = subject else { since = nil; last = nil; return 0 }
        if let l = last, Coach.dist(l, s.centre) > 0.18 { since = now }
        if since == nil { since = now }
        last = s.centre
        return now - (since ?? now)
    }

    mutating func reset() { since = nil; last = nil }
}

/// Fires once when the subject has been lined up and still for long enough, then waits until the
/// framing has been broken with the subject still in view before it will fire again.
struct AutoShutter {
    private(set) var armed = true
    private var since: TimeInterval?

    mutating func step(now: TimeInterval, present: Bool, aligned: Bool, moved: CGFloat) -> Bool {
        if !armed {
            if present, !aligned { armed = true }
            since = nil
            return false
        }
        guard present, aligned, moved <= 0.015 else { since = nil; return false }
        if since == nil { since = now }
        if now - (since ?? now) >= 0.6 {
            armed = false
            since = nil
            return true
        }
        return false
    }
}

/// Decides where the lens should be. Each frame carries the zoom it was taken at, so the answer is an
/// absolute zoom and a late or repeated frame cannot push it further than intended.
struct AutoZoom {
    private var quietUntil: TimeInterval = 0

    /// The zoom to move to, or nil to stay put. `current` is where the lens is heading now.
    mutating func step(now: TimeInterval, subject: Subject?, frameZoom: CGFloat, ramping: Bool,
                       current: CGFloat, base: CGFloat, cap: CGFloat, want: CGFloat? = nil) -> CGFloat? {
        if ramping {
            quietUntil = max(quietUntil, now + 0.25)
            return nil
        }
        guard now >= quietUntil, let s = subject, frameZoom > 0, current > 0 else { return nil }
        let to = min(max(frameZoom * Coach.zoomRatio(s, want: want), base), max(base, cap))
        let rel = to / current
        guard rel >= 1.12 || rel <= 0.88 else { return nil }
        quietUntil = now + 0.4
        return to
    }
}
