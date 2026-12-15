import SwiftUI
import AVKit
import ImageIO

struct AirPlayPicker: UIViewRepresentable {
    let lightIcons: Bool
    func makeUIView(context: Context) -> AVRoutePickerView { AVRoutePickerView() }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = lightIcons ? .white : .black
        view.activeTintColor = .systemTeal
    }
}

struct ArtworkStage: View {
    let track: Track
    let size: CGFloat
    let vinyl: Bool
    let running: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            Vinyl(track: track, size: size, running: running && vinyl && !reduced)
                .opacity(vinyl ? 1 : 0)
            if !vinyl { Cover(track: track, size: size) }
        }
        .id(track.id)
        .shadow(color: .black.opacity(0.24), radius: 20, y: 13)
        .transition(.opacity)
        .animation(reduced ? nil : .easeInOut(duration: 0.35), value: track.id)
        .animation(reduced ? nil : .easeInOut(duration: 0.28), value: vinyl)
    }
}

struct VinylRotationController {
    private var accumulated = 0.0
    private var started: ContinuousClock.Instant?

    func angle(at now: ContinuousClock.Instant) -> Double {
        guard let started else { return accumulated }
        let interval = started.duration(to: now).components
        return accumulated + 18 * max(0, Double(interval.seconds) + Double(interval.attoseconds) / 1e18)
    }

    mutating func setPlaying(_ playing: Bool, at now: ContinuousClock.Instant) {
        guard playing != (started != nil) else { return }
        accumulated = angle(at: now)
        started = playing ? now : nil
    }
}

private struct Vinyl: View {
    let track: Track
    let size: CGFloat
    let running: Bool
    @State private var rotation = VinylRotationController()

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { _ in
                ZStack {
                    Circle().fill(Color(white: 0.066))
                    Canvas { context, bounds in
                        for i in 0..<72 {
                            let pad = CGFloat(i) * bounds.width * 0.0035 + 4
                            let circle = Path(ellipseIn: CGRect(origin: .zero, size: bounds).insetBy(dx: pad, dy: pad))
                            context.stroke(circle, with: .color(.white.opacity(i.isMultiple(of: 12) ? 0.21 : 0.085)), lineWidth: 0.6)
                        }
                    }
                    Cover(track: track, size: size * 0.46).clipShape(Circle())
                        .overlay(Circle().stroke(.black, lineWidth: 3))
                    Circle().fill(.black).frame(width: 12, height: 12).overlay(Circle().stroke(.white.opacity(0.5)))
                }
                .rotationEffect(.degrees(rotation.angle(at: .now)))
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
            }
            Circle().stroke(AngularGradient(colors: [.clear, .white.opacity(0.16), .clear, .clear,
                .white.opacity(0.14), .clear, .clear], center: .center), lineWidth: size * 0.25)
                .padding(size * 0.13)
        }
        .frame(width: size, height: size)
        .onChange(of: running, initial: true) { _, active in
            rotation.setPlaying(active, at: .now)
        }
    }
}

struct Backdrop: View {
    let color: Color
    let dark: Bool
    let running: Bool

    var body: some View {
        let base = dark ? Color.black : Color.white
        ZStack {
            base
            color.opacity(dark ? 0.48 : 0.29)
            TimelineView(.animation(minimumInterval: 0.15, paused: !running)) { frame in
                let offset = sin(frame.date.timeIntervalSinceReferenceDate / 8)
                RadialGradient(colors: [color.opacity(0.76), .clear],
                               center: UnitPoint(x: 0.45 + 0.3 * offset, y: 0.26),
                               startRadius: 0, endRadius: 460)
                    .blur(radius: 36)
            }
            LinearGradient(stops: [.init(color: base.opacity(0.45), location: 0),
                                   .init(color: .clear, location: 0.28),
                                   .init(color: base.opacity(0.53), location: 0.62),
                                   .init(color: base.opacity(0.66), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }.ignoresSafeArea().accessibilityHidden(true)
    }

    // Prefer chromatic clusters over grey letterboxing.
    nonisolated static func dominant(_ url: URL) -> [Double] {
        let fallback = [0.15, 0.58, 0.55]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true,
                 kCGImageSourceThumbnailMaxPixelSize: 40] as CFDictionary),
              let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
                bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pointer = context.data?.assumingMemoryBound(to: UInt8.self) else { return fallback }
        context.draw(image, in: CGRect(x: 0,y: 0,width: 32,height: 32))
        var bins = [Int: Double]()
        for i in stride(from: 0, to: 4096, by: 4) {
            let r = Int(pointer[i]), g = Int(pointer[i+1]), b = Int(pointer[i+2])
            let saturation = max(r,g,b) - min(r,g,b)
            let key = (r / 32) * 64 + (g / 32) * 8 + b / 32
            bins[key, default: 0] += Double(4 + saturation)
        }
        guard let key = bins.max(by: { $0.value < $1.value })?.key else { return fallback }
        return [key / 64, key / 8 % 8, key % 8].map { (Double($0) + 0.5) / 8 }
    }
}
