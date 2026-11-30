import CoreGraphics
import Foundation

// What the ideal shot of this subject looks like, worked out from well-made photos that resemble the
// live view: how large the subject is in them and where it sits. No camera or screen in here.

/// One reference photo, reduced to what matters for framing. Boxes are fractions of the frame from the top left.
struct RefPhoto {
    var kind: UInt8        // 0 face, 1 person, 2 animal, 3 object, 255 no subject
    var box: CGRect
    var anchor: CGPoint
}

struct Neighbour {
    var photo: RefPhoto
    var similarity: Float
    /// One of the user's own photos, which count for more.
    var own: Bool
}

/// Measurements of many photos, each with a fingerprint, and the search for the ones most like a given frame.
/// The file layout is written by ios/reference/main.swift and by `encoded()`.
final class RefLibrary {
    static let magic = Array("PLRF".utf8)

    let dim: Int
    /// Fingerprints are unit length, stored as a byte per number: value / scale * 127.
    let scale: Float
    private(set) var photos: [RefPhoto] = []
    private var vectors: [Int8] = []

    var count: Int { photos.count }

    init(dim: Int, scale: Float) {
        self.dim = dim
        self.scale = scale
    }

    convenience init?(data: Data) {
        guard data.count >= 24, Array(data.prefix(4)) == RefLibrary.magic else { return nil }
        var at = 4
        func u32() -> Int {
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }
            at += 4
            return Int(v)
        }
        let version = u32(), n = u32(), d = u32(), labels = u32()
        let sc = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: Float32.self) }
        at += 4
        guard version == 1, d > 0, d <= 4096, sc > 0 else { return nil }
        for _ in 0..<labels {
            guard at < data.count else { return nil }
            at += 1 + Int(data[data.startIndex + at])
        }
        let size = d + 32
        guard data.count >= at + n * size else { return nil }
        self.init(dim: d, scale: sc)
        vectors.reserveCapacity(n * d)
        photos.reserveCapacity(n)
        let start = at
        data.withUnsafeBytes { raw in
            for i in 0..<n {
                let base = start + i * size
                vectors.append(contentsOf: UnsafeRawBufferPointer(rebasing: raw[base..<(base + d)]).bindMemory(to: Int8.self))
                var f = [CGFloat](repeating: 0, count: 6)
                for j in 0..<6 { f[j] = CGFloat(raw.loadUnaligned(fromByteOffset: base + d + 8 + j * 4, as: Float32.self)) }
                photos.append(RefPhoto(kind: raw[base + d], box: CGRect(x: f[0], y: f[1], width: f[2], height: f[3]), anchor: CGPoint(x: f[4], y: f[5])))
            }
        }
    }

    func add(vector: [Float], photo: RefPhoto) {
        guard vector.count == dim else { return }
        var n: Float = 0
        for x in vector { n += x * x }
        n = n > 0 ? n.squareRoot() : 1
        for x in vector { vectors.append(Int8(max(-127, min(127, (x / n / scale * 127).rounded())))) }
        photos.append(photo)
    }

    /// The fingerprint of photo i, as it was stored.
    func vector(_ i: Int) -> [Float] {
        let back = scale / 127
        return (0..<dim).map { Float(vectors[i * dim + $0]) * back }
    }

    func encoded() -> Data {
        var out = Data()
        func put<T>(_ v: T) { var x = v; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        out.append(contentsOf: RefLibrary.magic)
        put(UInt32(1)); put(UInt32(count)); put(UInt32(dim)); put(UInt32(0)); put(Float32(scale))
        for i in 0..<count {
            vectors.withUnsafeBufferPointer { v in
                out.append(contentsOf: UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(v)[(i * dim)..<((i + 1) * dim)]))
            }
            let p = photos[i]
            out.append(p.kind)
            out.append(contentsOf: [UInt8](repeating: 0, count: 7))
            for v in [p.box.minX, p.box.minY, p.box.width, p.box.height, p.anchor.x, p.anchor.y] { put(Float32(v)) }
        }
        return out
    }

    /// The k photos most like this fingerprint, most alike first, added to `out`.
    func nearest(to vector: [Float], k: Int, own: Bool, into out: inout [Neighbour]) {
        guard vector.count == dim, count > 0 else { return }
        var n: Float = 0
        for x in vector { n += x * x }
        n = n > 0 ? n.squareRoot() : 1
        let unit = vector.map { $0 / n }
        let total = count, d = dim
        var sims = [Float](repeating: 0, count: total)
        let back = scale / 127
        vectors.withUnsafeBufferPointer { ref in
            unit.withUnsafeBufferPointer { q in
                for i in 0..<total {
                    var s: Float = 0
                    let base = i * d
                    for j in 0..<d { s += q[j] * Float(ref[base + j]) }
                    sims[i] = s * back
                }
            }
        }
        let order = (0..<total).sorted { sims[$0] > sims[$1] }
        for i in order.prefix(k) { out.append(Neighbour(photo: photos[i], similarity: sims[i], own: own)) }
    }
}

/// The framing to aim for.
struct IdealShot: Equatable {
    /// How large the subject should be: its height for a face or person, the square root of its area otherwise.
    var size: CGFloat
    /// Where its anchor should sit.
    var anchor: CGPoint
    /// How many similar photos this rests on. Zero means the usual conventions.
    var count: Int
    /// How many of those are the user's own.
    var own: Int
}

enum Ideal {
    /// Photos less alike than this say nothing useful about the frame in hand.
    static let minSimilarity: Float = 0.6
    /// Fewer matching photos than this and the conventions are used alone.
    static let minCount = 6

    static func code(_ k: SubjectKind) -> UInt8 {
        switch k {
        case .face: return 0
        case .body: return 1
        case .animal: return 2
        default: return 3
        }
    }

    static func size(kind: UInt8, box: CGRect) -> CGFloat {
        kind <= 1 ? box.height : (max(0, box.width) * max(0, box.height)).squareRoot()
    }

    static func size(of s: Subject) -> CGFloat { size(kind: code(s.kind), box: s.box) }

    private static func nearest(_ v: CGFloat, _ options: [CGFloat]) -> CGFloat {
        var best = options[0]
        for o in options where abs(o - v) < abs(best - v) { best = o }
        return best
    }

    /// The usual way to frame this kind of subject, starting from how it is framed now.
    /// A face snaps to the nearest standard framing, so the advice tidies the shot being taken, not a different one.
    static func convention(for s: Subject) -> IdealShot {
        let third: [CGFloat] = [1.0 / 3.0, 0.5, 2.0 / 3.0]
        switch s.kind {
        case .face:
            // face height for a close-up, head and shoulders, half length, full length; and the eye line that goes with each
            let framings: [(CGFloat, CGFloat)] = [(0.30, 0.40), (0.20, 0.37), (0.13, 0.31), (0.075, 0.24)]
            let now = max(s.box.height, 0.001)
            var pick = framings[0]
            for f in framings where abs(log(f.0 / now)) < abs(log(pick.0 / now)) { pick = f }
            let x: CGFloat = pick.0 >= 0.19 ? 0.5 : nearest(s.anchor.x, third)
            return IdealShot(size: pick.0, anchor: CGPoint(x: x, y: pick.1), count: 0, own: 0)
        case .body:
            let wanted = min(max(s.box.height, 0.45), 0.8)
            return IdealShot(size: wanted, anchor: CGPoint(x: nearest(s.anchor.x, third), y: 0.3), count: 0, own: 0)
        case .animal:
            let wanted = min(max(Ideal.size(of: s), 0.35), 0.6)
            return IdealShot(size: wanted, anchor: CGPoint(x: nearest(s.anchor.x, [0.38, 0.5, 0.62]), y: 0.52), count: 0, own: 0)
        default:
            let wanted = min(max(Ideal.size(of: s), 0.33), 0.62)
            let x = nearest(s.anchor.x, third), y = nearest(s.anchor.y, third)
            return IdealShot(size: wanted, anchor: CGPoint(x: x, y: y), count: 0, own: 0)
        }
    }

    private static func weightedMedian(_ values: [CGFloat], _ weights: [Double]) -> CGFloat {
        let order = values.indices.sorted { values[$0] < values[$1] }
        let total = weights.reduce(0, +)
        var run = 0.0
        for i in order {
            run += weights[i]
            if run >= total / 2 { return values[i] }
        }
        return values[order.last ?? 0]
    }

    /// What photos like this one do with a subject of this kind: its typical size, how far from the middle it
    /// sits, and how high. Nil when too few are alike. Only photos with the same kind of subject count:
    /// a landscape says nothing about how to frame a face.
    static func typical(kind: UInt8, near: [Neighbour]) -> (size: CGFloat, off: CGFloat, y: CGFloat, count: Int, own: Int)? {
        let alike = near.filter { $0.photo.kind == kind && $0.similarity >= minSimilarity && Ideal.size(kind: kind, box: $0.photo.box) > 0.01 }
        guard alike.count >= minCount else { return nil }
        let weights = alike.map { exp(Double($0.similarity - 1) * 10) * ($0.own ? 2.5 : 1) }
        return (weightedMedian(alike.map { Ideal.size(kind: kind, box: $0.photo.box) }, weights),
                weightedMedian(alike.map { abs($0.photo.anchor.x - 0.5) }, weights),
                weightedMedian(alike.map { $0.photo.anchor.y }, weights),
                alike.count, alike.filter { $0.own }.count)
    }

    /// The framing that photos like this one use, leaning on the conventions when few photos are alike.
    static func plan(for s: Subject, near: [Neighbour]) -> IdealShot {
        let base = convention(for: s)
        let kind = code(s.kind)
        guard let seen = typical(kind: kind, near: near) else { return base }
        // the more photos agree, the more they outweigh the convention
        let t = CGFloat(seen.count) / CGFloat(seen.count + minCount)
        let limits: (CGFloat, CGFloat) = kind == 0 ? (0.06, 0.42) : kind == 1 ? (0.2, 0.92) : (0.15, 0.75)
        let wanted = min(max(base.size + (seen.size - base.size) * t, limits.0), limits.1)
        // photos say how far from the middle the subject sits; which side is the side it is already on
        let side: CGFloat = s.anchor.x >= 0.5 ? 1 : -1
        let x: CGFloat = seen.off < 0.07 ? 0.5 : 0.5 + side * min(seen.off, 0.24)
        let anchor = CGPoint(x: base.anchor.x + (x - base.anchor.x) * t, y: base.anchor.y + (min(max(seen.y, 0.15), 0.8) - base.anchor.y) * t)
        return IdealShot(size: wanted, anchor: anchor, count: seen.count, own: seen.own)
    }

    // MARK: how to hold the camera

    static let foodScenes: Set<String> = ["food", "baked_goods", "bread", "cake", "cupcake", "dessert", "drink", "fruit", "meat", "pasta", "pizza", "salad",
                                          "sandwich", "seafood", "soup", "sushi", "vegetable", "coffee", "cocktail", "ice_cream", "chocolate", "candy",
                                          "tableware", "plate", "bowl", "cup", "tea_drink", "wine", "beer", "drinking_glass"]
    static let buildingScenes: Set<String> = ["building", "skyscraper", "castle", "house_single", "tower", "monument", "bridge", "cityscape", "lighthouse",
                                              "barn", "ruins", "arch", "museum", "stadium"]

    /// One thing about the camera's angle that photos of this kind get right. `pitchDown` is how far the camera
    /// points below level, in degrees. Empty when there is nothing to say.
    static func tip(kind: SubjectKind?, box: CGRect?, scenes: [String], pitchDown: Double?) -> String {
        guard let pitch = pitchDown else { return "" }
        if kind == .animal {
            return pitch > 25 ? "Get down to its eye level" : ""
        }
        if kind == .face || kind == .body {
            // a full-length person shot from above loses their legs
            let full = kind == .body ? (box?.height ?? 0) > 0.5 : (box?.height ?? 1) < 0.1
            return full && pitch > 14 ? "Hold the phone upright, lower down: tilting it shortens legs" : ""
        }
        if scenes.contains(where: { foodScenes.contains($0) }) {
            if pitch < 25 { return "Food reads best from about 45 degrees or straight above" }
            if pitch > 58, pitch < 76 { return "Go straight above it, or drop back to 45 degrees" }
            return ""
        }
        if scenes.contains(where: { buildingScenes.contains($0) }) {
            return abs(pitch) > 7 && abs(pitch) < 35 ? "Hold the phone upright so the walls stay straight" : ""
        }
        return ""
    }
}
