import CoreGraphics
import Foundation

// Checks for the coach's reasoning. Built and run on the build Mac with plain swiftc, next to Coach.swift.

var failed = 0
var passed = 0

func check(_ ok: Bool, _ what: String) {
    if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
}

func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
func near(_ a: CGFloat, _ b: CGFloat, _ e: CGFloat = 0.001) -> Bool { abs(a - b) <= e }

// Choosing the subject
do {
    var d = Detections()
    check(Coach.pick(d, near: nil) == nil, "nothing found gives no subject")

    d.objects = [box(0.1, 0.05, 0.8, 0.2)]
    d.faces = [box(0.4, 0.6, 0.12, 0.09)]
    check(Coach.pick(d, near: nil)?.kind == .face, "a clear face beats a larger salient object")

    d.faces = [box(0.4, 0.6, 0.04, 0.03)]
    check(Coach.pick(d, near: nil)?.kind == .object, "a tiny face away from a large salient object does not take over")

    d.objects = [box(0.3, 0.5, 0.3, 0.4)]
    check(Coach.pick(d, near: nil)?.kind == .face, "a small face inside the salient object is the subject")

    d = Detections()
    d.faces = [box(0.4, 0.6, 0.02, 0.015)]
    d.objects = [box(0.1, 0.1, 0.2, 0.2)]
    check(Coach.pick(d, near: nil)?.kind == .object, "a face too small to trust is ignored")

    d = Detections()
    d.bodies = [box(0.3, 0.3, 0.3, 0.7)]
    d.objects = [box(0.0, 0.0, 0.9, 0.2)]
    let p = Coach.pick(d, near: nil)
    check(p?.kind == .body, "a person facing away beats a salient object")
    check(near(p?.anchor.y ?? 0, 0.3 + 0.7 * 0.2), "a person's anchor is near the head")

    d = Detections()
    d.animals = [box(0.5, 0.5, 0.3, 0.3)]
    d.objects = [box(0.0, 0.0, 0.5, 0.4)]
    check(Coach.pick(d, near: nil)?.kind == .animal, "a pet beats a salient object")

    d = Detections()
    d.faces = [box(0.1, 0.3, 0.1, 0.08), box(0.7, 0.3, 0.12, 0.09)]
    check(near(Coach.pick(d, near: nil)?.box.minX ?? 0, 0.7), "with two faces the larger one is chosen")
    check(near(Coach.pick(d, near: CGPoint(x: 0.15, y: 0.34))?.box.minX ?? 0, 0.1), "the face that was already the subject is kept")

    d.tracked = box(0.4, 0.7, 0.2, 0.15)
    check(Coach.pick(d, near: nil)?.kind == .tapped, "a tapped thing overrides faces elsewhere")
    d.tracked = box(0.68, 0.28, 0.16, 0.12)
    check(Coach.pick(d, near: nil)?.kind == .face, "tapping a face follows that face")

    let f = Coach.faceSubject(box(0.45, 0.3, 0.1, 0.08), bodies: [])
    check(near(f.anchor.y, 0.3 + 0.08 * 0.42), "a face is placed by its eye line")
    check(f.frameBox.width > 0.3 && f.frameBox.height > 0.25, "a face is framed as head and shoulders")
    check(f.keep.width < f.frameBox.width, "what must stay in view is tighter than the framing")
}

// Placing it
do {
    let s = Coach.plain(.object, box(0.45, 0.45, 0.1, 0.1))
    var a = Coach.place(s, guide: .thirds, wasAligned: false)
    check(a.state == .move, "an object in the middle is off the thirds")
    check(a.place == "Off the thirds", "label for off the thirds")
    check(a.target != nil && Coach.dist(a.target!, CGPoint(x: 1.0 / 3, y: 1.0 / 3)) < 0.5, "a thirds point is the mark")

    // Subject left of and above its mark: it must slide right and down, so the camera pans left and tilts up.
    let s2 = Coach.plain(.object, box(0.5, 0.52, 0.1, 0.1))   // centre 0.55, 0.57 -> mark 0.667, 0.667
    a = Coach.place(s2, guide: .thirds, wasAligned: false)
    check(near(a.target?.x ?? 0, 2.0 / 3), "nearest mark is chosen")
    check(a.primary == "Pan left and tilt up", "direction words: \(a.primary)")

    let s3 = Coach.plain(.object, box(0.72, 0.62, 0.1, 0.1))  // centre 0.77, 0.67 -> must slide left
    a = Coach.place(s3, guide: .thirds, wasAligned: false)
    check(a.primary == "Pan right", "pan right when the subject is right of its mark: \(a.primary)")

    let on = Coach.plain(.object, box(0.2833, 0.2833, 0.1, 0.1))
    a = Coach.place(on, guide: .thirds, wasAligned: false)
    check(a.aligned && a.primary == "Lined up. Shoot.", "on a thirds point reads as lined up")

    let drift = Coach.plain(.object, box(0.2833 + 0.06, 0.2833, 0.1, 0.1))
    check(!Coach.place(drift, guide: .thirds, wasAligned: false).aligned, "a little off is not lined up from cold")
    check(Coach.place(drift, guide: .thirds, wasAligned: true).aligned, "but it holds once it was lined up")

    let face = Coach.faceSubject(box(0.45, 0.2, 0.1, 0.08), bodies: [])
    a = Coach.place(face, guide: .thirds, wasAligned: false)
    check(near(a.target?.y ?? 0, 1.0 / 3) && near(a.target?.x ?? 0, 0.5), "a face is put on the top third, centre allowed")

    a = Coach.place(s, guide: .centre, wasAligned: false)
    check(a.aligned && a.place == "Centred", "centre guide accepts the middle")

    a = Coach.place(Coach.plain(.object, box(0.25, 0.25, 0.1, 0.1)), guide: .diagonal, wasAligned: false)
    check(a.aligned && a.place == "On the diagonal", "diagonal guide accepts a point on the diagonal")

    a = Coach.place(Coach.plain(.object, box(0.332, 0.332, 0.1, 0.1)), guide: .golden, wasAligned: false)
    check(a.aligned && a.place == "On a golden line", "golden guide uses 0.382")

    a = Coach.place(Coach.plain(.object, box(0.0, 0.4, 0.2, 0.2)), guide: .thirds, wasAligned: false)
    check(a.state == .cut && a.primary == "Pan left", "cut off on the left asks to pan left")

    a = Coach.place(Coach.plain(.body, box(0.3, 0.2, 0.3, 0.8)), guide: .thirds, wasAligned: false)
    check(a.state != .cut, "a person running out of the bottom is not cut off")

    a = Coach.place(Coach.plain(.object, box(0.1, 0.1, 0.8, 0.8)), guide: .thirds, wasAligned: false)
    check(a.aligned && a.place == "Centred", "a frame-filling subject is judged by its centre")
}

// Auto zoom
do {
    let mid = Coach.plain(.object, box(0.4, 0.4, 0.2, 0.2))
    check(near(Coach.zoomRatio(mid), 2.5, 0.01), "a centred object closes in until it is half the frame")

    let side = Coach.plain(.object, box(0.7, 0.4, 0.2, 0.2))
    check(near(Coach.zoomRatio(side), 0.45 / 0.4, 0.01), "an object off to the side limits the zoom so it stays in view")

    let edge = Coach.plain(.object, box(0.78, 0.4, 0.2, 0.2))
    check(Coach.zoomRatio(edge) < 1, "an object at the edge asks to back off")

    let face = Coach.faceSubject(box(0.45, 0.25, 0.1, 0.08), bodies: [])
    let r = Coach.zoomRatio(face)
    check(r > 1.5 && r < 2.2, "a face closes in to head and shoulders: \(r)")

    let low = Coach.faceSubject(box(0.45, 0.6, 0.1, 0.08), bodies: [box(0.3, 0.55, 0.4, 0.45)])
    check(Coach.zoomRatio(low) >= 0.99, "a body running out of the bottom does not force the zoom out: \(Coach.zoomRatio(low))")
}

// Auto zoom with frames that arrive late: it must settle in a move or two and not hunt.
func simulate(_ world: Subject, rampRate: Double) -> (zoom: CGFloat, moves: Int) {
    func seen(at z: CGFloat) -> Subject {
        func scale(_ r: CGRect) -> CGRect {
            CGRect(x: 0.5 + (r.minX - 0.5) * z, y: 0.5 + (r.minY - 0.5) * z, width: r.width * z, height: r.height * z)
        }
        return Subject(kind: world.kind, box: scale(world.box), frameBox: Coach.clip(scale(world.frameBox)), keep: Coach.clip(scale(world.keep)),
                       anchor: CGPoint(x: 0.5 + (world.anchor.x - 0.5) * z, y: 0.5 + (world.anchor.y - 0.5) * z))
    }
    var az = AutoZoom()
    var lens: CGFloat = 1, target: CGFloat = 1
    var moves = 0
    var pending: [(due: Double, zoom: CGFloat, ramping: Bool)] = []
    var t = 0.0
    while t < 12 {
        // the lens moves towards its target
        if rampRate <= 0 { lens = target } else if lens != target {
            let f = CGFloat(pow(2, rampRate * 0.02))
            lens = lens < target ? min(target, lens * f) : max(target, lens / f)
        }
        if Int((t * 50).rounded()) % 5 == 0 { pending.append((t + 0.16, lens, lens != target)) }
        while let p = pending.first, p.due <= t {
            pending.removeFirst()
            if let z = az.step(now: t, subject: seen(at: p.zoom), frameZoom: p.zoom, ramping: p.ramping, current: target, base: 1, cap: 4.5) {
                target = z
                moves += 1
            }
        }
        t += 0.02
    }
    return (lens, moves)
}

do {
    let face = Coach.faceSubject(box(0.265, 0.30375, 0.15, 0.1125), bodies: [])
    for rate in [0.0, 2.0] {
        let r = simulate(face, rampRate: rate)
        check(near(r.zoom, Coach.zoomRatio(face), 0.06), "face off to one side settles where it should (rate \(rate)): \(r.zoom)")
        check(r.moves >= 1 && r.moves <= 2, "and gets there in a move or two (rate \(rate)): \(r.moves)")
    }
    let small = Coach.plain(.object, box(0.46, 0.46, 0.08, 0.08))
    let r = simulate(small, rampRate: 2)
    check(near(r.zoom, 4.5, 0.01) && r.moves <= 2, "a small centred object runs to the limit and stops: \(r.zoom), \(r.moves) moves")

    let wide = Coach.plain(.object, box(0.2, 0.2, 0.6, 0.6))
    let w = simulate(wide, rampRate: 2)
    check(w.zoom == 1 && w.moves == 0, "a subject that already fills the frame is left alone")

    var az = AutoZoom()
    check(az.step(now: 1, subject: small, frameZoom: 1, ramping: true, current: 1, base: 1, cap: 4.5) == nil, "no decision while the lens is moving")
    check(az.step(now: 1.1, subject: small, frameZoom: 1, ramping: false, current: 1, base: 1, cap: 4.5) == nil, "nor just after it stops")
    check(az.step(now: 1.4, subject: small, frameZoom: 1, ramping: false, current: 1, base: 1, cap: 4.5) != nil, "then it decides")
    check(az.step(now: 3, subject: nil, frameZoom: 1, ramping: false, current: 2, base: 1, cap: 4.5) == nil, "no subject, no move")
}

// The ideal shot: conventions, similar photos, coaching towards them
do {
    // conventions snap a face to the nearest standard framing
    let headAndShoulders = Coach.faceSubject(box(0.42, 0.3, 0.16, 0.22), bodies: [])
    var c = Ideal.convention(for: headAndShoulders)
    check(near(c.size, 0.20) && near(c.anchor.x, 0.5) && c.count == 0, "a face near head-and-shoulders size is tidied to that framing, centred: \(c.size)")
    let far = Coach.faceSubject(box(0.2, 0.3, 0.06, 0.08), bodies: [])
    c = Ideal.convention(for: far)
    check(near(c.size, 0.075) && near(c.anchor.x, 1.0 / 3), "a small face is a full-length shot and may sit on a third: \(c.size) at \(c.anchor.x)")
    let small = Coach.plain(.object, box(0.45, 0.45, 0.1, 0.1))
    check(Ideal.convention(for: small).size >= 0.33, "a tiny object should be larger")
    check(near(Ideal.size(of: small), 0.1) && near(Ideal.size(of: far), 0.08), "size is the height of a face and the root of the area of anything else")

    // too few similar photos, or the wrong kind, changes nothing
    func ref(_ kind: UInt8, _ b: CGRect, _ sim: Float, own: Bool = false) -> Neighbour {
        Neighbour(photo: RefPhoto(kind: kind, box: b, anchor: CGPoint(x: b.midX, y: b.midY)), similarity: sim, own: own)
    }
    let few = [ref(3, box(0.2, 0.2, 0.6, 0.6), 0.8), ref(3, box(0.2, 0.2, 0.6, 0.6), 0.8)]
    check(Ideal.plan(for: small, near: few) == Ideal.convention(for: small), "two similar photos are not enough to go on")
    let wrong = (0..<20).map { _ in ref(0, box(0.4, 0.3, 0.2, 0.25), 0.9) }
    check(Ideal.plan(for: small, near: wrong).count == 0, "photos of faces say nothing about an object")
    let weak = (0..<20).map { _ in ref(3, box(0.2, 0.2, 0.6, 0.6), 0.4) }
    check(Ideal.plan(for: small, near: weak).count == 0, "photos that are not much alike are ignored")

    // enough similar photos move the target towards what they do
    let centred = (0..<24).map { i in ref(3, box(0.25, 0.3, 0.5, 0.5), 0.75 + Float(i % 5) * 0.02) }
    let p = Ideal.plan(for: small, near: centred)
    check(p.count == 24 && p.size > 0.42 && p.size <= 0.5 && near(p.anchor.x, 0.5, 0.04), "24 photos with a large centred subject: aim large and central (size \(p.size), x \(p.anchor.x))")
    let offside = (0..<24).map { _ in ref(3, box(0.1, 0.4, 0.3, 0.3), 0.8) }   // subject left of centre in the photos
    let right = Coach.plain(.object, box(0.6, 0.4, 0.2, 0.2))
    let q = Ideal.plan(for: right, near: offside)
    check(q.anchor.x > 0.62, "how far off-centre comes from the photos, which side from where the subject is now: \(q.anchor.x)")
    let mine = centred.prefix(6).map { n in ref(3, box(0.1, 0.1, 0.8, 0.8), n.similarity, own: true) } + (0..<10).map { _ in ref(3, box(0.4, 0.4, 0.2, 0.2), 0.8) }
    let m = Ideal.plan(for: small, near: mine)
    check(m.own == 6 && m.size > 0.5, "the user's own photos count for more than their number: size \(m.size)")

    // coaching: size first when zoom cannot do it, then place
    let ideal = IdealShot(size: 0.4, anchor: CGPoint(x: 0.5, y: 0.5), count: 12, own: 0)
    var g = Coach.guide(small, ideal: ideal, guide: .thirds, wasAligned: false, zoomIn: false, zoomOut: false)
    check(g.state == .size && g.primary == "Move closer" && g.place == "Like 12 photos", "too small and no zoom left: move closer (\(g.primary))")
    g = Coach.guide(small, ideal: ideal, guide: .thirds, wasAligned: false, zoomIn: true, zoomOut: false)
    check(g.aligned, "too small but auto zoom has room: that is the lens's job, and the placement is already right")
    check(g.ghost != nil && near(g.ghost!.width, 0.4) && near(g.ghost!.midX, 0.5), "the frame to fit shows the ideal size on the mark")
    let huge = Coach.plain(.object, box(0.1, 0.1, 0.8, 0.8))
    g = Coach.guide(huge, ideal: ideal, guide: .thirds, wasAligned: false, zoomIn: false, zoomOut: false)
    check(g.primary == "Step back", "too large: step back (\(g.primary))")
    let off = Coach.plain(.object, box(0.1, 0.3, 0.4, 0.4))
    g = Coach.guide(off, ideal: ideal, guide: .thirds, wasAligned: false, zoomIn: false, zoomOut: false)
    check(g.state == .move && g.primary == "Pan left", "right size, wrong place: pan (\(g.primary))")
    g = Coach.guide(off, ideal: ideal, guide: .centre, wasAligned: false, zoomIn: false, zoomOut: false)
    check(g.place == "Off centre", "an explicit centre guide still rules placement")
    let conv = Coach.guide(small, ideal: Ideal.convention(for: small), guide: .thirds, wasAligned: false, zoomIn: false, zoomOut: false)
    check(conv.place == "Usual framing", "with no similar photos it says it is going by the usual framing")

    // auto zoom aims for the ideal size
    check(near(Coach.zoomRatio(small, want: 0.3), 3.0, 0.01), "auto zoom closes in to the ideal size")
    check(near(Coach.zoomRatio(Coach.plain(.object, box(0.7, 0.45, 0.1, 0.1)), want: 0.3), 0.45 / 0.3, 0.01), "but still keeps the subject in view")

    // camera angle
    check(Ideal.tip(kind: .animal, box: nil, scenes: [], pitchDown: 40) == "Get down to its eye level", "a pet from above: get down")
    check(Ideal.tip(kind: .animal, box: nil, scenes: [], pitchDown: 5).isEmpty, "a pet at eye level: nothing to say")
    check(!Ideal.tip(kind: .object, box: nil, scenes: ["outdoor", "pizza"], pitchDown: 10).isEmpty, "food from too low gets a tip")
    check(Ideal.tip(kind: .object, box: nil, scenes: ["food"], pitchDown: 45).isEmpty && Ideal.tip(kind: .object, box: nil, scenes: ["food"], pitchDown: 88).isEmpty, "food at 45 degrees or from above is right")
    check(!Ideal.tip(kind: .object, box: nil, scenes: ["building"], pitchDown: -15).isEmpty, "a building with the phone tipped back gets a tip")
    check(Ideal.tip(kind: .object, box: nil, scenes: ["plant"], pitchDown: 30).isEmpty && Ideal.tip(kind: .face, box: box(0.4, 0.3, 0.2, 0.25), scenes: [], pitchDown: 30).isEmpty, "no tip where none applies")
    check(Ideal.tip(kind: .animal, box: nil, scenes: [], pitchDown: nil).isEmpty, "no tip without knowing the angle")

    // the library: write, read back, search
    let lib = RefLibrary(dim: 4, scale: 1.2)
    lib.add(vector: [1, 0, 0, 0], photo: RefPhoto(kind: 3, box: box(0.1, 0.2, 0.3, 0.4), anchor: CGPoint(x: 0.25, y: 0.4)))
    lib.add(vector: [0, 1, 0, 0], photo: RefPhoto(kind: 0, box: box(0.4, 0.3, 0.2, 0.25), anchor: CGPoint(x: 0.5, y: 0.4)))
    lib.add(vector: [0.7, 0.7, 0, 0], photo: RefPhoto(kind: 2, box: box(0, 0, 1, 1), anchor: CGPoint(x: 0.5, y: 0.5)))
    let back = RefLibrary(data: lib.encoded())
    check(back != nil && back!.count == 3 && back!.dim == 4 && back!.photos[1].kind == 0 && near(back!.photos[0].box.height, 0.4), "a library survives being written and read")
    var found: [Neighbour] = []
    back?.nearest(to: [2, 0.2, 0, 0], k: 2, own: true, into: &found)
    check(found.count == 2 && found[0].photo.kind == 3 && found[1].photo.kind == 2 && found[0].similarity > 0.95 && found[0].own, "the most similar photos come back first: \(found.map { $0.similarity })")
    check(RefLibrary(data: Data([1, 2, 3])) == nil && RefLibrary(data: Data("PLRFxxxxxxxxxxxxxxxxxxxxxxxx".utf8)) == nil, "a file that is not a library is refused")
}

// Lock and auto shutter
do {
    var lock = LockTracker()
    let s = Coach.plain(.object, box(0.4, 0.4, 0.2, 0.2))
    check(lock.step(now: 10, subject: s) == 0, "lock starts at zero")
    check(near(CGFloat(lock.step(now: 10.8, subject: s)), 0.8), "lock counts while the subject holds")
    let moved = Coach.plain(.object, box(0.05, 0.05, 0.2, 0.2))
    check(lock.step(now: 11, subject: moved) == 0, "a jump to something else restarts the lock")
    check(lock.step(now: 12, subject: nil) == 0, "losing the subject clears the lock")

    var sh = AutoShutter()
    check(!sh.step(now: 0, present: true, aligned: true, moved: 0), "does not fire at once")
    check(!sh.step(now: 0.3, present: true, aligned: true, moved: 0.05), "movement restarts the wait")
    check(!sh.step(now: 0.5, present: true, aligned: true, moved: 0), "still waiting")
    check(sh.step(now: 1.2, present: true, aligned: true, moved: 0), "fires when lined up and still")
    check(!sh.step(now: 3, present: true, aligned: true, moved: 0), "does not fire again while still lined up")
    check(!sh.step(now: 4, present: false, aligned: false, moved: 0), "losing the subject does not re-arm it")
    check(!sh.step(now: 5, present: true, aligned: true, moved: 0), "so coming back lined up does not fire")
    check(!sh.step(now: 6, present: true, aligned: false, moved: 0), "breaking the framing re-arms it")
    check(!sh.step(now: 6.1, present: true, aligned: true, moved: 0), "then it waits again")
    check(sh.step(now: 6.8, present: true, aligned: true, moved: 0), "and fires again")
}

print("coach tests: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
