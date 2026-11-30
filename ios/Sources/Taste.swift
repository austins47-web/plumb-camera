import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The photos the coach compares a live view against: a built-in library of well-made photos, measured
/// ahead of time, and the user's own, measured on this phone from photos they pick. Only measurements
/// are kept (a fingerprint, the subject's size and place), never the photos.
final class Taste: ObservableObject {
    /// How many of the user's own photos have been learned.
    @Published var ownCount = 0
    /// While picked photos are being learned, how far it has got. Empty when idle.
    @Published var learning = ""
    /// How many photos are built in.
    @Published var builtInCount = 0

    private var builtIn: RefLibrary?
    private var own: RefLibrary?
    private let lock = NSLock()
    private let work = DispatchQueue(label: "plumb.taste")
    private let file: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        file = docs.appendingPathComponent("own.plrf")
        if let url = Bundle.main.resourceURL?.appendingPathComponent("Library").appendingPathComponent("similar.plrf"),
           let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            builtIn = RefLibrary(data: data)
        }
        if let data = try? Data(contentsOf: file) { own = RefLibrary(data: data) }
        builtInCount = builtIn?.count ?? 0
        ownCount = own?.count ?? 0
    }

    /// The photos most like this fingerprint, the user's own and the built-in ones together, most alike first.
    func nearest(_ vector: [Float]) -> [Neighbour] {
        var out: [Neighbour] = []
        builtIn?.nearest(to: vector, k: 40, own: false, into: &out)
        lock.lock()
        own?.nearest(to: vector, k: 40, own: true, into: &out)
        lock.unlock()
        out.sort { $0.similarity > $1.similarity }
        return out
    }

    /// A small upright copy of a picked photo, for measuring.
    private static func small(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 448,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Measure photos the user is proud of and keep the measurements. Upright photos only, since the coach
    /// works with the phone upright. Calls back with how many were learned and how many were passed over.
    func learn(_ results: [PHPickerResult], done: @escaping (Int, Int) -> Void) {
        let total = results.count
        let type = UTType.image.identifier
        let teacher = Analyzer()
        final class Tally { var learned = 0; var skipped = 0 }
        let tally = Tally()
        func step(_ i: Int) {
            if i >= total {
                learning = ""
                lock.lock()
                let data = own?.encoded()
                let n = own?.count ?? 0
                lock.unlock()
                if let d = data { try? d.write(to: file, options: .atomic) }
                ownCount = n
                done(tally.learned, tally.skipped)
                return
            }
            learning = "Learning from photo \(i + 1) of \(total)"
            let provider = results[i].itemProvider
            guard provider.hasItemConformingToTypeIdentifier(type) else { tally.skipped += 1; step(i + 1); return }
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                self.work.async {
                    var ok = false
                    if let data = data, let image = Taste.small(data), image.height >= image.width,
                       let scene = teacher.describe(image: image), !scene.print.isEmpty {
                        let subject = Coach.pick(teacher.analyze(image: image), near: nil)
                        let photo = RefPhoto(kind: subject.map { Ideal.code($0.kind) } ?? 255, box: subject?.box ?? .zero,
                                             anchor: subject?.anchor ?? CGPoint(x: 0.5, y: 0.5))
                        self.lock.lock()
                        if self.own == nil { self.own = RefLibrary(dim: scene.print.count, scale: self.builtIn?.scale ?? 0.48) }
                        if let lib = self.own, lib.dim == scene.print.count {
                            lib.add(vector: scene.print, photo: photo)
                            ok = true
                        }
                        self.lock.unlock()
                    }
                    let learned = ok
                    DispatchQueue.main.async {
                        if learned { tally.learned += 1 } else { tally.skipped += 1 }
                        step(i + 1)
                    }
                }
            }
        }
        step(0)
    }

    func forget() {
        lock.lock()
        own = nil
        lock.unlock()
        try? FileManager.default.removeItem(at: file)
        ownCount = 0
    }
}
