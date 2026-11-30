import CoreGraphics
import Foundation
import ImageIO
import Vision

// Measures a folder of well-made photos with the app's own detectors and writes what the app needs
// to compare a live view against them: a fingerprint of each photo, what its subject is, how large
// the subject is and where it sits. Runs on the build Mac. The photos themselves are not kept.
//

struct Rec {
    var name: String
    var vec: [Float]
    var kind: UInt8          // 0 face, 1 person, 2 animal, 3 object, 255 none
    var box: CGRect
    var anchor: CGPoint
    var labels: [String]
}

// usage: refbuild measure <photo folder> <part file> <scene names file>
//        refbuild merge <library file> <report file> <part file>...
let args = CommandLine.arguments
var report: [String] = []
func say(_ s: String) { print(s); report.append(s) }
func put<T>(_ v: T, into d: inout Data) { var x = v; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }

struct Reader {
    let data: Data
    var at = 0
    mutating func take<T>(_: T.Type) -> T {
        let n = MemoryLayout<T>.size
        let v = data.subdata(in: at..<(at + n)).withUnsafeBytes { $0.loadUnaligned(as: T.self) }
        at += n
        return v
    }
    mutating func text() -> String {
        let n = Int(take(UInt8.self))
        let s = String(decoding: data.subdata(in: at..<(at + n)), as: UTF8.self)
        at += n
        return s
    }
}

guard args.count >= 5, args[1] == "measure" || args[1] == "merge" else { print("usage: refbuild measure <photos> <part> <scenes> | merge <library> <report> <part>..."); exit(2) }

if args[1] == "measure" {
    let folder = URL(fileURLWithPath: args[2])
    let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "jpg" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    print("photos to measure: \(files.count)")
    if let ids = try? VNClassifyImageRequest().supportedIdentifiers() {
        try? ids.joined(separator: "\n").write(toFile: args[4], atomically: true, encoding: .utf8)
    }
    var slots = [Rec?](repeating: nil, count: files.count)
    let lock = NSLock()
    let workers = max(1, ProcessInfo.processInfo.activeProcessorCount)
    let began = Date()
    var describing = true
    DispatchQueue.concurrentPerform(iterations: workers) { w in
        let analyzer = Analyzer()
        if !analyzer.canDescribe { lock.lock(); describing = false; lock.unlock(); return }
        var i = w
        while i < files.count {
            autoreleasepool {
                if let src = CGImageSourceCreateWithURL(files[i] as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
                   img.height >= img.width, let scene = analyzer.describe(image: img), !scene.print.isEmpty {
                    let subject = Coach.pick(analyzer.analyze(image: img), near: nil)
                    var kind: UInt8 = 255
                    if let s = subject {
                        switch s.kind {
                        case .face: kind = 0
                        case .body: kind = 1
                        case .animal: kind = 2
                        default: kind = 3
                        }
                    }
                    let rec = Rec(name: files[i].deletingPathExtension().lastPathComponent, vec: scene.print, kind: kind,
                                  box: subject?.box ?? .zero, anchor: subject?.anchor ?? CGPoint(x: 0.5, y: 0.5), labels: scene.labels.prefix(3).map { $0.name })
                    lock.lock(); slots[i] = rec; lock.unlock()
                }
            }
            i += workers
        }
    }
    guard describing else { print("this machine cannot make the fingerprints the app needs"); exit(3) }
    let found = slots.compactMap { $0 }
    print(String(format: "measured %d in %.0f s on %d workers", found.count, Date().timeIntervalSince(began), workers))
    guard let dim = found.first?.vec.count, dim > 0 else { print("nothing measured"); exit(4) }
    var part = Data()
    put(UInt32(found.count), into: &part); put(UInt32(dim), into: &part)
    for r in found where r.vec.count == dim {
        part.append(r.kind)
        for v in [r.box.minX, r.box.minY, r.box.width, r.box.height, r.anchor.x, r.anchor.y] { put(Float32(v), into: &part) }
        part.append(UInt8(min(3, r.labels.count)))
        for l in r.labels.prefix(3) { let b = Array(l.utf8.prefix(255)); part.append(UInt8(b.count)); part.append(contentsOf: b) }
        for v in r.vec { put(Float32(v), into: &part) }
    }
    try part.write(to: URL(fileURLWithPath: args[3]))
    print("part written: \(part.count / 1024) KB")
    exit(0)
}

// ---- merge the parts into one library
var recs: [Rec] = []
var dim = 0
for path in args[4...] {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)), d.count > 8 else { say("unreadable part: \(path)"); continue }
    var r = Reader(data: d)
    let n = Int(r.take(UInt32.self)), dm = Int(r.take(UInt32.self))
    if dim == 0 { dim = dm }
    guard dm == dim else { say("part with another fingerprint size: \(path)"); continue }
    for _ in 0..<n {
        guard r.at < d.count else { break }
        let kind = r.take(UInt8.self)
        var f: [CGFloat] = []
        for _ in 0..<6 { f.append(CGFloat(r.take(Float32.self))) }
        let nl = Int(r.take(UInt8.self))
        var labels: [String] = []
        for _ in 0..<nl { labels.append(r.text()) }
        var vec = [Float](repeating: 0, count: dim)
        for i in 0..<dim { vec[i] = r.take(Float32.self) }
        recs.append(Rec(name: "", vec: vec, kind: kind, box: CGRect(x: f[0], y: f[1], width: f[2], height: f[3]), anchor: CGPoint(x: f[4], y: f[5]), labels: labels))
    }
}
say("photos measured: \(recs.count)")
guard dim > 0, !recs.isEmpty else { say("nothing to merge"); try? report.joined(separator: "\n").write(toFile: args[3], atomically: true, encoding: .utf8); exit(4) }

// unit length, then eight bits each: the scale is the size only one value in a thousand exceeds
var all: [Float] = []
for i in recs.indices {
    let n = sqrt(recs[i].vec.reduce(0) { $0 + $1 * $1 })
    if n > 0 { recs[i].vec = recs[i].vec.map { $0 / n } }
    if i % 17 == 0 { all.append(contentsOf: recs[i].vec.map { abs($0) }) }
}
all.sort()
let scale = max(all[min(all.count - 1, Int(Double(all.count) * 0.999))], 1e-6)
say(String(format: "fingerprint: %d numbers, largest %.3f, scale %.4f", dim, all.last ?? 0, scale))

var labelIndex: [String: Int] = [:]
var labelNames: [String] = []
for r in recs { for l in r.labels where labelIndex[l] == nil { labelIndex[l] = labelNames.count; labelNames.append(l) } }

var out = Data()
out.append(contentsOf: Array("PLRF".utf8))
put(UInt32(1), into: &out); put(UInt32(recs.count), into: &out); put(UInt32(dim), into: &out); put(UInt32(labelNames.count), into: &out); put(Float32(scale), into: &out)
for l in labelNames { let b = Array(l.utf8.prefix(255)); out.append(UInt8(b.count)); out.append(contentsOf: b) }
for r in recs {
    out.append(contentsOf: r.vec.map { UInt8(bitPattern: Int8(max(-127, min(127, ($0 / scale * 127).rounded())))) })
    out.append(r.kind)
    out.append(UInt8(min(3, r.labels.count)))
    for j in 0..<3 { put(UInt16(j < r.labels.count ? labelIndex[r.labels[j]] ?? 0 : 0), into: &out) }
    for v in [r.box.minX, r.box.minY, r.box.width, r.box.height, r.anchor.x, r.anchor.y] { put(Float32(v), into: &out) }
}
try out.write(to: URL(fileURLWithPath: args[2]))
say("library: \(recs.count) photos, \(out.count / 1024) KB")

// ---- what the library looks like
func med(_ v: [CGFloat], _ q: Double = 0.5) -> CGFloat { let s = v.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * q))] }
let kindName: [UInt8: String] = [0: "face", 1: "person", 2: "animal", 3: "object", 255: "no subject"]
for k in [UInt8(0), 1, 2, 3, 255] {
    let g = recs.filter { $0.kind == k }
    if g.isEmpty { say("\(kindName[k]!): 0"); continue }
    let h = g.map { $0.box.height }, w = g.map { $0.box.width }, off = g.map { abs($0.anchor.x - 0.5) }, ay = g.map { $0.anchor.y }
    say(String(format: "%@: %d  height %.2f/%.2f/%.2f  width %.2f  off-centre %.2f/%.2f/%.2f  anchor y %.2f/%.2f/%.2f", kindName[k]!, g.count,
               Double(med(h, 0.25)), Double(med(h)), Double(med(h, 0.75)), Double(med(w)), Double(med(off, 0.25)), Double(med(off)), Double(med(off, 0.75)),
               Double(med(ay, 0.25)), Double(med(ay)), Double(med(ay, 0.75))))
}
var top: [String: Int] = [:]
for r in recs { if let l = r.labels.first { top[l, default: 0] += 1 } }
say("most common scenes: " + top.sorted { $0.value > $1.value }.prefix(70).map { "\($0.key) \($0.value)" }.joined(separator: ", "))

// ---- do neighbours make sense? for a sample, the 20 most similar photos, and how often they share the subject kind
func sim(_ a: [Float], _ b: [Float]) -> Float { var s: Float = 0; for i in 0..<a.count { s += a[i] * b[i] }; return s }
var agree = 0, total = 0
var sims: [Float] = []
let step = max(1, recs.count / 240)
var shown = 0
for i in stride(from: 0, to: recs.count, by: step) {
    var near: [(Int, Float)] = []
    for j in recs.indices where j != i { near.append((j, sim(recs[i].vec, recs[j].vec))) }
    near.sort { $0.1 > $1.1 }
    let k = near.prefix(20)
    agree += k.filter { recs[$0.0].kind == recs[i].kind }.count
    total += k.count
    sims.append(k.last?.1 ?? 0)
    if shown < 24 {
        shown += 1
        say("  \(kindName[recs[i].kind]!) [\(recs[i].labels.joined(separator: " "))] -> " + k.prefix(6).map { "\(kindName[recs[$0.0].kind]!):\(recs[$0.0].labels.first ?? "?")(\(String(format: "%.2f", $0.1)))" }.joined(separator: "  "))
    }
}
sims.sort()
say(String(format: "neighbours sharing the subject kind: %.0f%% (%d checks); similarity of the 20th neighbour: median %.2f, low %.2f", 100 * Double(agree) / Double(max(1, total)), total, sims[sims.count / 2], sims[sims.count / 10]))
try? report.joined(separator: "\n").write(toFile: args[3], atomically: true, encoding: .utf8)
