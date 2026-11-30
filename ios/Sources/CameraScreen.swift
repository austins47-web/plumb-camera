import SwiftUI

enum Theme {
    static let bg = Color(red: 0.098, green: 0.102, blue: 0.102)
    static let accent = Color(red: 1.0, green: 0.353, blue: 0.235)
    static let ok = Color(red: 0.36, green: 0.86, blue: 0.54)
    static let warn = Color(red: 1.0, green: 0.74, blue: 0.28)
    static let chip = Color.black.opacity(0.58)
}

// MARK: overlay pieces

struct GuideLines: Shape {
    let kind: GuideKind

    func path(in r: CGRect) -> Path {
        var p = Path()
        func line(_ a: CGPoint, _ b: CGPoint) { p.move(to: a); p.addLine(to: b) }
        switch kind {
        case .thirds, .golden:
            let a: CGFloat = kind == .golden ? 0.382 : 1.0 / 3.0
            for f in [a, 1 - a] {
                line(CGPoint(x: r.width * f, y: 0), CGPoint(x: r.width * f, y: r.height))
                line(CGPoint(x: 0, y: r.height * f), CGPoint(x: r.width, y: r.height * f))
            }
        case .diagonal:
            line(CGPoint(x: 0, y: 0), CGPoint(x: r.width, y: r.height))
            line(CGPoint(x: r.width, y: 0), CGPoint(x: 0, y: r.height))
        case .centre:
            let c = CGPoint(x: r.midX, y: r.midY), l: CGFloat = 16
            line(CGPoint(x: c.x - l, y: c.y), CGPoint(x: c.x + l, y: c.y))
            line(CGPoint(x: c.x, y: c.y - l), CGPoint(x: c.x, y: c.y + l))
        case .off:
            break
        }
        return p
    }
}

/// Corner ticks around what the coach has taken as the subject.
struct Corners: Shape {
    let rect: CGRect

    func path(in _: CGRect) -> Path {
        var p = Path()
        let l = min(rect.width, rect.height) * 0.22
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1), (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1), (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1),
        ]
        for (c, sx, sy) in corners {
            p.move(to: CGPoint(x: c.x + sx * l, y: c.y))
            p.addLine(to: c)
            p.addLine(to: CGPoint(x: c.x, y: c.y + sy * l))
        }
        return p
    }
}

/// The mark the subject should sit on.
struct TargetMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), rad = min(r.width, r.height) / 2
        p.addEllipse(in: CGRect(x: c.x - rad * 0.55, y: c.y - rad * 0.55, width: rad * 1.1, height: rad * 1.1))
        for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
            p.move(to: CGPoint(x: c.x + CGFloat(dx) * rad * 0.55, y: c.y + CGFloat(dy) * rad * 0.55))
            p.addLine(to: CGPoint(x: c.x + CGFloat(dx) * rad, y: c.y + CGFloat(dy) * rad))
        }
        return p
    }
}

struct CoachOverlay: View {
    let subject: Subject?
    let advice: Advice
    let locked: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            if let s = subject, let a = advice.anchor {
                let ok = advice.aligned
                let tint: Color = ok ? Theme.ok : (advice.state == .cut ? Theme.warn : Color.white)
                let p = CGPoint(x: a.x * w, y: a.y * h)
                let r = min(max(max(s.box.width * w, s.box.height * h) * 0.5, 22), 84)
                Corners(rect: CGRect(x: s.box.minX * w, y: s.box.minY * h, width: s.box.width * w, height: s.box.height * h))
                    .stroke(tint.opacity(0.75), lineWidth: 1.5)
                if let ghost = advice.ghost, !ok, advice.state != .cut {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                        .frame(width: max(8, ghost.width * w), height: max(8, ghost.height * h))
                        .position(x: ghost.midX * w, y: ghost.midY * h)
                }
                if let t = advice.target, !ok {
                    let q = CGPoint(x: t.x * w, y: t.y * h)
                    Path { path in
                        path.move(to: p)
                        path.addLine(to: q)
                    }
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                    TargetMark()
                        .stroke(Theme.accent, lineWidth: 2.5)
                        .frame(width: 34, height: 34)
                        .position(q)
                }
                Circle()
                    .stroke(tint, lineWidth: locked ? 3.5 : 2)
                    .frame(width: r * 2, height: r * 2)
                    .position(p)
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .position(p)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A short line that stays level with the ground while the phone leans.
struct LevelLine: View {
    let deg: Double

    var body: some View {
        HStack(spacing: 44) {
            Rectangle().frame(width: 44, height: 2)
            Rectangle().frame(width: 44, height: 2)
        }
        .foregroundColor(abs(deg) <= 1.2 ? Theme.ok : Color.white)
        .rotationEffect(.degrees(-deg))
        .allowsHitTesting(false)
    }
}

struct Chip: View {
    let text: String
    var tint: Color = .white

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold))
            .kerning(0.6)
            .foregroundColor(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Theme.chip)
            .clipShape(Capsule())
    }
}

// MARK: options

struct OptionsSheet: View {
    @ObservedObject var coach: CoachEngine
    @ObservedObject var cam: Camera
    @ObservedObject var taste: Taste
    var onDump: () -> Void = {}
    var onTeach: () -> Void = {}
    var version = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Guide") {
                    Picker("Guide", selection: $coach.guide) {
                        ForEach(GuideKind.allCases) { k in Text(k.label).tag(k) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Timer") {
                    Picker("Timer", selection: $coach.timerSeconds) {
                        Text("Off").tag(0)
                        Text("3 s").tag(3)
                        Text("10 s").tag(10)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle("Auto zoom", isOn: $coach.autoZoom)
                    Toggle("Auto shutter", isOn: $coach.autoShutter)
                    Toggle("Level", isOn: $coach.showLevel)
                    if cam.hasTorch {
                        Toggle("Torch", isOn: Binding(get: { cam.torchOn }, set: { cam.setTorch($0) }))
                    }
                } footer: {
                    Text("Auto zoom closes in once the subject is locked, and backs off if it nears the edge. Auto shutter takes the photo when the subject is lined up and the phone is still.")
                }
                Section("The ideal shot") {
                    Button("Teach it with your photos") { onTeach() }
                    if taste.ownCount > 0 {
                        Button("Forget my \(taste.ownCount) photos", role: .destructive) { taste.forget() }
                    }
                    Text("The coach compares what you are shooting with \(taste.builtInCount) well-made photos and aims for the framing the most similar ones use: how large the subject is and where it sits. Pick photos you are proud of and it leans on those most. They are measured on this phone and only the measurements are kept. Upright photos only for now.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Section {
                    Button("Photo dump") { onDump() }
                } footer: {
                    Text("Pick a batch of photos from your library and get a set that is ready to post: repeats and duds out, one shape, even light, in order.\n\nPlumb " + version)
                }
            }
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: the screen

struct CameraScreen: View {
    @StateObject private var cam = Camera()
    @StateObject private var coach = CoachEngine()
    @StateObject private var editor = Editor()
    @State private var showEditor = false
    @State private var showPicker = false
    @State private var pickingToTeach = false
    @Environment(\.scenePhase) private var phase
    @State private var showOptions = UserDefaults.standard.bool(forKey: "demoSheet")

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "native \(v) (\(b))"
    }

    @State private var learningText = ""

    private var zoomText: String {
        let z = cam.zoomShown
        return (z < 1 || z != z.rounded() ? String(format: "%.1f", Double(z)) : String(Int(z))) + "x"
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 8) {
                topBar
                viewfinder
                adviceBar
                zoomRow
                bottomRow
                Spacer(minLength: 0)
            }
        }
        .overlay {
            if !editor.gathering.isEmpty || !learningText.isEmpty {
                ZStack {
                    Color.black.opacity(0.72).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView().tint(.white)
                        Text(editor.gathering.isEmpty ? learningText : editor.gathering)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .onAppear {
            coach.attach(cam)
            cam.start()
            coach.start()
            let ed = editor
            cam.onPhoto = { data in ed.add(photoData: data) }
            editor.onCamera = { showEditor = false }
            // In the demo scene a tap or the editor can be asked for at launch, so both can be checked.
            let d = UserDefaults.standard
            if cam.demo > 0, d.bool(forKey: "demoEdit") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if let jpeg = DemoScene.render(scene: 1, zoom: 1).image.jpegData(compressionQuality: 0.9) { ed.add(photoData: jpeg) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    ed.demo = true
                    ed.open()
                    showEditor = true
                }
                if d.bool(forKey: "demoSave"), !d.bool(forKey: "demoDump") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 18) { ed.demoPress("bSave") }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 28) { ed.demoPress("bDevice") }
                }
            }
            if cam.demo > 0, d.bool(forKey: "demoDump") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    ed.demo = true
                    var shots: [Data] = []
                    let views: [(Int, CGFloat)] = [(1, 1.0), (1, 1.6), (2, 1.0), (2, 1.5), (1, 2.6), (2, 2.2), (1, 1.0)]
                    for (scene, zoom) in views {
                        if let jpeg = DemoScene.render(scene: scene, zoom: zoom).image.jpegData(compressionQuality: 0.9) { shots.append(jpeg) }
                    }
                    ed.demoDump(shots)
                    showEditor = true
                }
                if d.bool(forKey: "demoSave") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 45) { ed.demoPress("bDumpSave") }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { ed.demoPress("bDevice") }
                }
            }
            if cam.demo > 0, d.object(forKey: "demoTapX") != nil {
                let p = CGPoint(x: d.double(forKey: "demoTapX"), y: d.double(forKey: "demoTapY"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { coach.tap(at: p) }
            }
        }
        .onChange(of: phase) { p in
            if p == .active {
                if !showEditor {
                    cam.start()
                    coach.start()
                }
            } else if p == .background {
                cam.stop()
                coach.stop()
            }
        }
        .onReceive(cam.taste.$learning) { learningText = $0 }
        .onChange(of: showEditor) { on in
            // The camera rests while the editor is up.
            if on {
                cam.stop()
                coach.stop()
            } else {
                cam.start()
                coach.start()
            }
        }
        .fullScreenCover(isPresented: $showEditor) {
            ZStack(alignment: .bottom) {
                Theme.bg.ignoresSafeArea()
                EditorView(editor: editor)
                if !editor.demoNote.isEmpty {
                    Chip(text: editor.demoNote, tint: Theme.ok).padding(.bottom, 70)
                }
            }
        }
        .sheet(isPresented: $showOptions) {
            OptionsSheet(coach: coach, cam: cam, taste: cam.taste, onDump: {
                // One screen has to finish leaving before the next can arrive.
                showOptions = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    pickingToTeach = false
                    showPicker = true
                }
            }, onTeach: {
                showOptions = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    pickingToTeach = true
                    showPicker = true
                }
            }, version: version)
                .presentationDetents([.medium, .large])
        }
    }

    private var topBar: some View {
        HStack {
            Text("P L U M B")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
            Spacer()
            Button(action: {
                pickingToTeach = false
                showPicker = true
            }) {
                Text("PHOTO DUMP")
                    .font(.system(size: 13, weight: .bold))
                    .kerning(0.6)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Capsule())
            }
            .accessibilityLabel("Photo dump: pick a batch of photos from your library")
            .sheet(isPresented: $showPicker) {
                BatchPicker { results in
                    showPicker = false
                    if results.isEmpty { return }
                    if pickingToTeach {
                        cam.taste.learn(results) { learned, skipped in
                            cam.status = "Learned from \(learned) of your photos" + (skipped > 0 ? ", passed over \(skipped) that are not upright" : "")
                        }
                        return
                    }
                    editor.gather(results) { ok in
                        // Let the picker finish leaving before the editor arrives.
                        if ok { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showEditor = true } }
                    }
                }
                .ignoresSafeArea()
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 2)
    }

    private var viewfinder: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if let f = cam.demoFrame {
                    Image(uiImage: f).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                } else {
                    PreviewView(camera: cam)
                }
                GuideLines(kind: coach.guide)
                    .stroke(Color.white.opacity(0.6), lineWidth: 1)
                    .allowsHitTesting(false)
                CoachOverlay(subject: coach.subject, advice: coach.advice, locked: coach.locked)
                if coach.showLevel, let t = coach.tiltDeg {
                    LevelLine(deg: t)
                }
                if coach.count > 0 {
                    Text("\(coach.count)")
                        .font(.system(size: 120, weight: .heavy))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.6), radius: 8)
                        .allowsHitTesting(false)
                }
                if cam.denied {
                    Text(cam.status)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(24)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onTapGesture { p in
                guard size.width > 0, size.height > 0 else { return }
                coach.tap(at: CGPoint(x: p.x / size.width, y: p.y / size.height))
                cam.focus(atLayerPoint: p)
            }
            .overlay(alignment: .bottomLeading) { chips }
            .overlay(alignment: .topTrailing) { zoomChip }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipped()
    }

    private var chips: some View {
        HStack(spacing: 6) {
            if let s = coach.subject {
                if coach.tapped {
                    Button(action: { coach.clearTap() }) {
                        Chip(text: "Your pick \u{00D7}", tint: Theme.accent)
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel("Stop following your pick and choose the subject automatically")
                } else {
                    Chip(text: s.kind.label)
                }
                if !coach.advice.place.isEmpty {
                    Chip(text: coach.advice.place + ((coach.plan?.own ?? 0) > 0 ? ", \(coach.plan?.own ?? 0) yours" : ""),
                         tint: coach.advice.aligned ? Theme.ok : (coach.advice.state == .cut ? Theme.warn : .white))
                }
            }
            if coach.showLevel, let t = coach.tiltDeg {
                Chip(text: abs(t) <= 1.2 ? "Level" : String(format: "Tilted %.1f°", abs(t)), tint: abs(t) <= 1.2 ? Theme.ok : Theme.warn)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private var zoomChip: some View {
        Button(action: { coach.autoZoom.toggle() }) {
            Chip(text: coach.autoZoom ? "Auto zoom · " + zoomText : "Auto zoom off", tint: coach.autoZoom ? Theme.ok : .white)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .accessibilityLabel(coach.autoZoom ? "Auto zoom is on. Turn off" : "Auto zoom is off. Turn on")
    }

    private var adviceBar: some View {
        VStack(spacing: 2) {
            Text(cam.denied ? "" : coach.advice.primary)
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(coach.advice.aligned ? Theme.ok : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(cam.denied ? "" : (cam.status.isEmpty ? coach.tip : cam.status))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.7))
                .lineLimit(1)
                .frame(height: 16)
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
    }

    private var zoomRow: some View {
        HStack(spacing: 10) {
            ForEach(cam.zoomStops) { stop in
                Button(action: { cam.setZoom(stop) }) {
                    Text(stop.label + "x")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(cam.zoom == stop.shown ? .black : .white)
                        .frame(minWidth: 52, minHeight: 44)
                        .background(cam.zoom == stop.shown ? Color.white : Color.white.opacity(0.14))
                        .clipShape(Capsule())
                }
                .accessibilityLabel("Zoom " + stop.label + " times")
            }
        }
    }

    private var bottomRow: some View {
        HStack {
            Button(action: {
                editor.open()
                showEditor = true
            }) {
                ZStack {
                    if let t = cam.lastThumb {
                        Image(uiImage: t).resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.1)
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    if editor.waiting > 0 {
                        Text("\(editor.waiting)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.accent)
                            .clipShape(Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(3)
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityLabel(editor.waiting > 0 ? "Open the editor. \(editor.waiting) new photos" : "Open the editor")

            Spacer()

            Button(action: { coach.pressShutter() }) {
                ZStack {
                    Circle().stroke(Color.white, lineWidth: 4).frame(width: 78, height: 78)
                    Circle().fill(cam.busy || coach.count > 0 ? Theme.accent : Color.white).frame(width: 62, height: 62)
                    if coach.timerSeconds > 0, coach.count == 0 {
                        Text("\(coach.timerSeconds)s")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(.black)
                    }
                }
            }
            .disabled(!cam.ready || cam.busy)
            .accessibilityLabel(coach.count > 0 ? "Cancel the countdown" : "Take photo")

            Spacer()

            Button(action: { showOptions = true }) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 56, height: 56)
                    .background(Color.white.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityLabel("Options")
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 10)
    }
}
