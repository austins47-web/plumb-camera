import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

/// The editor is the same page as the web version, shipped inside the app and shown in a web view,
/// so reframing, Auto, looks, blur behind and the roll all behave exactly as they do there.
/// This class serves the page's files, hands it the photos the camera takes, and saves what it exports.
final class Editor: NSObject, ObservableObject, WKURLSchemeHandler, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    /// Photos taken since the editor last had them.
    @Published var waiting = 0
    /// While a picked batch is being read for a photo dump, how far it has got. Empty when idle.
    @Published var gathering = ""
    /// The page asked to go back to the camera.
    var onCamera: (() -> Void)?
    /// In the demo scene only: what happened to the last save, so it can be seen in a screenshot.
    @Published var demoNote = ""
    var demo = false

    private(set) lazy var webView: WKWebView = makeWebView()
    private var photos: [String: URL] = [:]
    private var queue: [String] = []
    private var scripts: [String] = []
    private var demoSaves = 0
    private var pageReady = false
    private var loaded = false
    private var counter = 0
    private let work = DispatchQueue(label: "plumb.editor")

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(self, forURLScheme: "plumb")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "plumb")
        let view = WKWebView(frame: .zero, configuration: config)
        let ground = UIColor(red: 0.098, green: 0.102, blue: 0.102, alpha: 1)
        view.isOpaque = false
        view.backgroundColor = ground
        view.scrollView.backgroundColor = ground
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = self
        return view
    }

    /// Load the page if it is not loaded yet, and hand over anything the camera has taken.
    func open() {
        if !loaded, let url = URL(string: "plumb://app/index.html") {
            loaded = true
            webView.load(URLRequest(url: url))
        }
        flush()
    }

    /// A photo the camera just took. A copy sized for editing is made off the main thread and kept for the page.
    func add(photoData: Data) {
        work.async {
            guard let file = Editor.editingCopy(of: photoData) else { return }
            DispatchQueue.main.async {
                self.counter += 1
                let path = "native/photo/\(self.counter).jpg"
                self.photos[path] = file
                self.queue.append(path)
                self.waiting = self.queue.count
            }
        }
    }

    /// An upright JPEG no longer than the editor can use on its long side. The full-size original is already in Photos.
    private static func editingCopy(of data: Data, maxEdge: Int = 4608) -> URL? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.92) else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("plumb-" + UUID().uuidString + ".jpg")
        do {
            try jpeg.write(to: file, options: .atomic)
            return file
        } catch {
            return nil
        }
    }

    private func flush() {
        guard pageReady else { return }
        if !queue.isEmpty {
            let list = queue
            queue = []
            waiting = 0
            if let json = try? JSONSerialization.data(withJSONObject: list), let text = String(data: json, encoding: .utf8) {
                webView.evaluateJavaScript("if (window.__plumbNative) { window.__plumbNative.add(" + text + "); } true;", completionHandler: nil)
            }
        }
        let lines = scripts
        scripts = []
        for line in lines { webView.evaluateJavaScript(line, completionHandler: nil) }
    }

    /// Run a line of script in the page as soon as it is ready.
    private func run(_ line: String) {
        scripts.append(line)
        flush()
    }

    /// Open the editor on its photo dump, where a batch can be picked from the library.
    func openDump() {
        open()
        run("(function () { var b = document.getElementById('bDump'); if (b) { b.click(); } })(); true;")
    }

    /// When a photo says it was taken, in milliseconds, or 0. Photos taken seconds apart are likely the same moment.
    private static func takenAt(_ data: Data) -> Double {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return 0 }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = format.date(from: text) else { return 0 }
        return (date.timeIntervalSince1970 * 1000).rounded()
    }

    /// A batch picked from the library for a photo dump. Each photo is read and copied at a working size,
    /// one at a time so memory stays level, then the whole batch goes to the page together.
    func gather(_ results: [PHPickerResult], done: @escaping (Bool) -> Void) {
        let total = results.count
        let type = UTType.image.identifier
        final class Batch { var items: [[String: Any]] = [] }
        let batch = Batch()
        func step(_ i: Int) {
            if i >= total {
                gathering = ""
                if batch.items.isEmpty {
                    done(false)
                } else {
                    if let json = try? JSONSerialization.data(withJSONObject: batch.items), let text = String(data: json, encoding: .utf8) {
                        open()
                        run("window.__plumbNative.dump(" + text + "); true;")
                    }
                    done(true)
                }
                return
            }
            gathering = "Getting photo \(i + 1) of \(total)"
            let provider = results[i].itemProvider
            guard provider.hasItemConformingToTypeIdentifier(type) else { step(i + 1); return }
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                let file = data.flatMap { Editor.editingCopy(of: $0, maxEdge: 3072) }
                let taken = data.map { Editor.takenAt($0) } ?? 0
                DispatchQueue.main.async {
                    if let f = file {
                        self.counter += 1
                        let path = "native/photo/\(self.counter).jpg"
                        self.photos[path] = f
                        batch.items.append(["u": path, "t": taken])
                    }
                    step(i + 1)
                }
            }
        }
        step(0)
    }

    /// Demo scene only: hand a batch of pictures straight to the photo dump.
    func demoDump(_ images: [Data]) {
        var paths: [String] = []
        for data in images {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("plumb-" + UUID().uuidString + ".jpg")
            if (try? data.write(to: file, options: .atomic)) == nil { continue }
            counter += 1
            let path = "native/photo/\(counter).jpg"
            photos[path] = file
            paths.append(path)
        }
        guard let json = try? JSONSerialization.data(withJSONObject: paths), let text = String(data: json, encoding: .utf8) else { return }
        open()
        run("window.__plumbNative.dump(" + text + "); true;")
    }

    // MARK: the page's files

    private static func mime(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "json": return "application/json"
        case "css": return "text/css; charset=utf-8"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "webmanifest": return "application/manifest+json"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL, userInfo: nil))
            return
        }
        var path = url.path
        while path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty { path = "index.html" }

        var file: URL?
        var once = false
        if path.hasPrefix("native/photo/") {
            file = photos[path]
            once = true
        } else if !path.contains("..") {
            file = Bundle.main.resourceURL?.appendingPathComponent("web").appendingPathComponent(path)
        }
        var data: Data?
        if let f = file { data = try? Data(contentsOf: f) }
        let body = data ?? Data()
        let headers = ["Content-Type": data == nil ? "text/plain" : Editor.mime(path), "Content-Length": String(body.count), "Cache-Control": "no-store"]
        guard let response = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotParseResponse, userInfo: nil))
            return
        }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(body)
        urlSchemeTask.didFinish()
        // The page keeps its own copy of a photo once it has read it.
        if once, data != nil, let f = file {
            photos.removeValue(forKey: path)
            try? FileManager.default.removeItem(at: f)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    // MARK: messages from the page

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else {
            replyHandler(nil, "bad message")
            return
        }
        switch type {
        case "ready":
            pageReady = true
            replyHandler(true, nil)
            flush()
        case "camera":
            replyHandler(true, nil)
            onCamera?()
        case "instagram":
            replyHandler(true, nil)
            if let app = URL(string: "instagram://app") {
                UIApplication.shared.open(app, options: [:]) { ok in
                    if !ok, let web = URL(string: "https://www.instagram.com/") { UIApplication.shared.open(web, options: [:], completionHandler: nil) }
                }
            }
        case "save":
            guard let text = body["data"] as? String, let data = Data(base64Encoded: text) else {
                replyHandler(nil, "bad data")
                return
            }
            let note: (String) -> Void = { [weak self] text in
                guard let self = self, self.demo else { return }
                if text.hasPrefix("saved") {
                    self.demoSaves += 1
                    self.demoNote = "saved \(self.demoSaves) to Photos, last " + text.dropFirst(17)
                } else {
                    self.demoNote = text
                }
            }
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { auth in
                guard auth == .authorized || auth == .limited else {
                    DispatchQueue.main.async {
                        note("save refused: Photos access is off")
                        replyHandler(nil, "Photos access is off")
                    }
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }, completionHandler: { ok, _ in
                    DispatchQueue.main.async {
                        note(ok ? "saved to Photos: \(data.count / 1024) KB" : "save failed")
                        if ok { replyHandler(true, nil) } else { replyHandler(nil, "not saved") }
                    }
                })
            }
        default:
            replyHandler(nil, "unknown message")
        }
    }

    /// Demo scene only: press a button in the page by its id.
    func demoPress(_ id: String) {
        webView.evaluateJavaScript("(function () { var b = document.getElementById('" + id + "'); if (b) { b.click(); } return !!b; })();", completionHandler: nil)
    }

    /// If the system reclaims the page's memory, load it again so the editor is not left blank.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageReady = false
        webView.reload()
    }
}

/// Puts the editor's one web view on screen. The same view is reused each time, so the roll stays loaded.
struct EditorView: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = UIColor(red: 0.098, green: 0.102, blue: 0.102, alpha: 1)
        attach(to: host)
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        if editor.webView.superview !== host { attach(to: host) }
    }

    private func attach(to host: UIView) {
        let web = editor.webView
        web.removeFromSuperview()
        web.frame = host.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(web)
    }
}
