import SwiftUI

struct ThirdsGrid: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                let w = g.size.width, h = g.size.height
                for i in 1...2 {
                    let x = w * CGFloat(i) / 3, y = h * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                }
            }
            .stroke(Color.white.opacity(0.75), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

struct CameraScreen: View {
    @StateObject private var cam = Camera()
    @Environment(\.scenePhase) private var phase

    private let accent = Color(red: 1.0, green: 0.35, blue: 0.24)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Text("P L U M B")
                        .font(.system(size: 20, weight: .bold, design: .default))
                        .foregroundColor(.white)
                    Spacer()
                    Text("native 0.1")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)

                ZStack {
                    PreviewView(session: cam.session)
                    ThirdsGrid()
                    if cam.denied {
                        Text(cam.status)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(24)
                    }
                }
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .clipped()

                Text(cam.denied ? "" : cam.status)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(height: 20)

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

                HStack {
                    Group {
                        if let t = cam.lastThumb {
                            Image(uiImage: t).resizable().scaledToFill()
                        } else {
                            Color.white.opacity(0.1)
                        }
                    }
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)

                    Spacer()

                    Button(action: { cam.capture() }) {
                        ZStack {
                            Circle().stroke(Color.white, lineWidth: 4).frame(width: 78, height: 78)
                            Circle().fill(cam.busy ? accent : Color.white).frame(width: 62, height: 62)
                        }
                    }
                    .disabled(!cam.ready || cam.busy)
                    .accessibilityLabel("Take photo")

                    Spacer()

                    Text("\(cam.saved)")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 54, height: 54)
                        .background(Color.white.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("\(cam.saved) photos saved")
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 10)

                Spacer(minLength: 0)
            }
        }
        .onAppear { cam.start() }
        .onChange(of: phase) { p in
            if p == .active {
                cam.start()
            } else if p == .background {
                cam.stop()
            }
        }
    }
}
