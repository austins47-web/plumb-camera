import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Finds what is in a frame with the phone's own vision models: faces, people (including from behind),
/// cats and dogs, and whatever draws the eye. It also follows a thing the user tapped from frame to frame.
/// Frames must arrive upright. Call `analyze` from one queue only.
final class Analyzer {
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let bodyRequest = VNDetectHumanRectanglesRequest()
    private let animalRequest = VNRecognizeAnimalsRequest()
    private let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()

    private var sequence = VNSequenceRequestHandler()
    private var trackRequest: VNTrackObjectRequest?

    private let lock = NSLock()
    private var seed: CGRect?
    private var wantStop = false

    private enum Input {
        case buffer(CVPixelBuffer)
        case image(CGImage)
    }

    init() {
        #if targetEnvironment(simulator)
        for r in [faceRequest, bodyRequest, animalRequest, saliencyRequest] as [VNRequest] { r.usesCPUOnly = true }
        #endif
    }

    /// Start following whatever is inside this box (fractions of the frame, from the top left).
    func track(_ box: CGRect) {
        lock.lock(); seed = box; wantStop = false; lock.unlock()
    }

    func stopTracking() {
        lock.lock(); seed = nil; wantStop = true; lock.unlock()
    }

    func analyze(buffer: CVPixelBuffer) -> Detections { run(.buffer(buffer)) }

    func analyze(image: CGImage) -> Detections { run(.image(image)) }

    /// Vision measures from the bottom left; the rest of the app measures from the top left. The flip is its own inverse.
    private static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    private func run(_ input: Input) -> Detections {
        var d = Detections()
        let handler: VNImageRequestHandler
        switch input {
        case .buffer(let b): handler = VNImageRequestHandler(cvPixelBuffer: b, orientation: .up, options: [:])
        case .image(let i): handler = VNImageRequestHandler(cgImage: i, orientation: .up, options: [:])
        }
        // One at a time, so a detector that fails on this frame does not take the others with it.
        let requests: [VNRequest] = [faceRequest, bodyRequest, animalRequest, saliencyRequest]
        for r in requests { try? handler.perform([r]) }

        d.faces = (faceRequest.results ?? []).map { Analyzer.flip($0.boundingBox) }
        d.bodies = (bodyRequest.results ?? []).map { Analyzer.flip($0.boundingBox) }
        d.animals = (animalRequest.results ?? []).map { Analyzer.flip($0.boundingBox) }
        if let s = saliencyRequest.results?.first, let found = s.salientObjects {
            d.objects = found.map { Analyzer.flip($0.boundingBox) }
        }

        lock.lock()
        let newSeed = seed
        let stop = wantStop
        seed = nil
        wantStop = false
        lock.unlock()

        if stop || newSeed != nil {
            // A fresh handler lets go of the old tracker.
            trackRequest = nil
            sequence = VNSequenceRequestHandler()
        }
        if let s = newSeed {
            let start = VNDetectedObjectObservation(boundingBox: Analyzer.flip(Coach.clip(s)))
            let r = VNTrackObjectRequest(detectedObjectObservation: start)
            r.trackingLevel = .accurate
            #if targetEnvironment(simulator)
            r.usesCPUOnly = true
            #endif
            trackRequest = r
        }
        if let r = trackRequest {
            do {
                switch input {
                case .buffer(let b): try sequence.perform([r], on: b, orientation: .up)
                case .image(let i): try sequence.perform([r], on: i, orientation: .up)
                }
                let first: VNObservation? = r.results?.first
                if let o = first as? VNDetectedObjectObservation, o.confidence >= 0.3 {
                    r.inputObservation = o
                    d.tracked = Analyzer.flip(o.boundingBox)
                } else {
                    trackRequest = nil
                    sequence = VNSequenceRequestHandler()
                }
            } catch {
                trackRequest = nil
                sequence = VNSequenceRequestHandler()
            }
        }
        return d
    }
}
