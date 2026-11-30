import CoreGraphics
import Foundation

// Does the library earn its place? For photos in it, set each aside in turn and ask the others, by
// similarity alone, how large its subject is and where it sits. If photos that look alike are framed
// alike, that answer should beat the one-size answer for the kind (the middle value over all photos).
// Run on the build Mac next to Coach.swift and Ideal.swift:  librarytest <similar.plrf>

guard CommandLine.arguments.count > 1, let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])), let lib = RefLibrary(data: data) else {
    print("library check: no library to read")
    exit(0)
}
func med(_ v: [CGFloat]) -> CGFloat { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
let names: [UInt8: String] = [0: "face", 1: "person", 2: "animal", 3: "object"]
print("library check: \(lib.count) photos, fingerprint of \(lib.dim)")
for kind in [UInt8(0), 1, 2, 3] {
    let all = (0..<lib.count).filter { lib.photos[$0].kind == kind && Ideal.size(kind: kind, box: lib.photos[$0].box) > 0.01 }
    guard all.count >= 12 else { print("  \(names[kind]!): \(all.count) photos, too few to check"); continue }
    let sizes = all.map { Ideal.size(kind: kind, box: lib.photos[$0].box) }, offs = all.map { abs(lib.photos[$0].anchor.x - 0.5) }, ys = all.map { lib.photos[$0].anchor.y }
    let mSize = med(sizes), mOff = med(offs), mY = med(ys)
    let step = max(1, all.count / 250)
    var eSize: [CGFloat] = [], gSize: [CGFloat] = [], eOff: [CGFloat] = [], gOff: [CGFloat] = [], eY: [CGFloat] = [], gY: [CGFloat] = []
    var asked = 0, counts: [CGFloat] = [], sims: [CGFloat] = []
    for i in stride(from: 0, to: all.count, by: step) {
        asked += 1
        var near: [Neighbour] = []
        lib.nearest(to: lib.vector(all[i]), k: 41, own: false, into: &near)
        near.removeFirst()   // itself
        sims.append(CGFloat(near.filter { $0.photo.kind == kind }.prefix(6).last?.similarity ?? 0))
        guard let seen = Ideal.typical(kind: kind, near: near) else { continue }
        counts.append(CGFloat(seen.count))
        eSize.append(abs(log(seen.size / sizes[i]))); gSize.append(abs(log(mSize / sizes[i])))
        eOff.append(abs(seen.off - offs[i])); gOff.append(abs(mOff - offs[i]))
        eY.append(abs(seen.y - ys[i])); gY.append(abs(mY - ys[i]))
    }
    print(String(format: "  %@: %d photos (typical size %.2f, off-centre %.2f, height %.2f); %d asked, %d%% had enough similar photos (about %.0f each; 6th most similar of the kind %.2f)",
                 names[kind]!, all.count, Double(mSize), Double(mOff), Double(mY), asked, Int(100 * Double(eSize.count) / Double(max(1, asked))), Double(med(counts)), Double(med(sims))))
    if eSize.count >= 8 {
        print(String(format: "      size error, similar photos against one-size: x%.2f vs x%.2f   off-centre: %.3f vs %.3f   height: %.3f vs %.3f",
                     exp(Double(med(eSize))), exp(Double(med(gSize))), Double(med(eOff)), Double(med(gOff)), Double(med(eY)), Double(med(gY))))
    }
}
