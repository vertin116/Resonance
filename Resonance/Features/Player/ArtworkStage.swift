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
        .shadow(color: ResonanceDesign.shadow, radius: 18, y: 11)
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var rotation = VinylRotationController()

    var body: some View {
        ZStack {
            // Circular grooves are invariant under rotation.
            ZStack {
                    Circle().fill(Color(white: 0.066))
                    Canvas { context, bounds in
                        for i in 0..<72 {
                            let pad = CGFloat(i) * bounds.width * 0.0035 + 4
                            let circle = Path(ellipseIn: CGRect(origin: .zero, size: bounds).insetBy(dx: pad, dy: pad))
                            context.stroke(circle, with: .color(.white.opacity(i.isMultiple(of: 12) ? 0.21 : 0.085)), lineWidth: 0.6)
                        }
                    }
            }
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { _ in
                ZStack {
                    Cover(track: track, size: size * 0.49).clipShape(Circle())
                        .overlay(Circle().stroke(.black, lineWidth: 3))
                    Circle().fill(.black).frame(width: 12, height: 12).overlay(Circle().stroke(.white.opacity(0.5)))
                }
                .rotationEffect(.degrees(rotation.angle(at: .now)))
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
            }
            Circle().stroke(AngularGradient(colors: [.clear, .white.opacity(0.16), .clear, .clear,
                .white.opacity(0.14), .clear, .clear], center: .center), lineWidth: size * 0.25)
                .padding(size * 0.13)
            VStack(spacing: 0) {
                Circle().fill(.gray.gradient).frame(width: size * 0.073)
                    .overlay(Circle().fill(.black).padding(size * 0.022))
                Capsule().fill(.linearGradient(colors: [.gray, .white, .gray], startPoint: .leading, endPoint: .trailing))
                    .frame(width: size * 0.014, height: size * 0.30)
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.3)).frame(width: size * 0.034, height: size * 0.08)
                    .rotationEffect(.degrees(18), anchor: .top)
            }
            .shadow(color:.black.opacity(0.42), radius: 3, y: 3)
            .rotationEffect(.degrees(running ? 28 : 1), anchor: UnitPoint(x: 0.5, y: 0.08))
            .position(x: size * 0.94, y: size * 0.25)
            .animation(reduced ? nil : .easeInOut(duration: 0.46), value: running)
            .accessibilityHidden(true)
        }
        .frame(width: size, height: size)
        .onChange(of: running, initial: true) { _, active in
            rotation.setPlaying(active, at: .now)
        }
    }
}

struct CoverPalette: Sendable {
    let primary: Color
    let secondary: Color
    let accent: Color
    let night: Color
    let day: Color

    static let fallback = CoverPalette(primary: .teal, secondary: .indigo, accent: .teal,
                                       night: Color(white:0.075), day: Color(white:0.95))
}

actor PaletteCache {
    static let shared = PaletteCache()
    private var entries: [ArtworkKey: CoverPalette] = [:]

    func palette(_ key: ArtworkKey?) -> CoverPalette {
        guard let key, let url = key.url else { return .fallback }
        if let value = entries[key] { return value }
        let value = extract(url)
        if entries.count >= 96, let oldest = entries.keys.first { entries.removeValue(forKey: oldest) }
        entries[key] = value
        return value
    }

    private func extract(_ url: URL) -> CoverPalette {
        let fallback = CoverPalette.fallback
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
        let ordered = bins.keys.sorted { bins[$0,default:0] > bins[$1,default:0] }
        guard let first = ordered.first else { return fallback }
        func rgb(_ k: Int) -> [Double] {
            [k / 64, k / 8 % 8, k % 8].map { (Double($0) + 0.5) / 8 }
        }
        let base = rgb(first)
        let other = ordered.dropFirst().first { candidate in
            zip(base,rgb(candidate)).reduce(0.0) { $0 + abs($1.0 - $1.1) } > 0.55
        } ?? first
        func color(_ v: [Double], _ amount: Double = 1, _ white: Double = 0) -> Color {
            Color(red:v[0]*amount+white, green:v[1]*amount+white, blue:v[2]*amount+white)
        }
        let accent = ordered.prefix(12).max { a,b in
            func chroma(_ k: Int) -> Double {
                let v = rgb(k)
                return (v.max() ?? 0) - (v.min() ?? 0)
            }
            return chroma(a) < chroma(b)
        } ?? first
        return CoverPalette(primary:color(base), secondary:color(rgb(other)), accent:color(rgb(accent)),
                            night:color(base,0.16), day:color(base,0.16,0.84))
    }
}

struct Backdrop: View {
    let palette: CoverPalette
    let track: Track
    let mode: BackdropMode
    let dark: Bool
    let running: Bool
    @Environment(PlaybackCoordinator.self) private var player
    var body: some View {
        let base = dark ? Color.black : Color.white
        ZStack {
            base
            if mode != .system {
                dark ? palette.night : palette.day
                if mode == .blur, player.library.artKey(track).url != nil {
                    GeometryReader { proxy in
                        Cover(track: track, size: max(proxy.size.width,proxy.size.height))
                            .id(track.id).transition(.opacity)
                            .frame(width:proxy.size.width,height:proxy.size.height)
                            .blur(radius:52).opacity(0.34)
                    }
                } else if mode == .palette || mode == .flow {
                    TimelineView(.animation(minimumInterval: 0.15, paused: !running || mode != .flow)) { frame in
                        let x = mode == .flow ? sin(frame.date.timeIntervalSinceReferenceDate / 10) : 0
                        RadialGradient(colors: [palette.primary, palette.secondary, .clear],
                                       center: UnitPoint(x: 0.48 + 0.26 * x, y: 0.28),
                                       startRadius: 0, endRadius: 510).opacity(0.45)
                    }
                }
                LinearGradient(colors:[base.opacity(0.44),.clear,base.opacity(0.54)],
                               startPoint:.top,endPoint:.bottom)
            }
        }.ignoresSafeArea().accessibilityHidden(true)
    }
}
