import SwiftUI
import ImageIO

struct ArtworkKey: Hashable, Sendable {
    let id: UUID
    let url: URL?
    let revision: UUID?
    let seed: String

    var hue: Double {
        let hash = seed.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return Double(hash % 360) / 360
    }
}

@MainActor final class ArtworkStore {
    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<CGImage?, Never>] = [:]

    init() {
        cache.totalCostLimit = 40 * 1024 * 1024
        cache.countLimit = 240
    }
    func purge() { cache.removeAllObjects() }

    func fallback(_ key: ArtworkKey, size: Int = 640) -> UIImage {
        let code = "generated-\(key.hue)-\(size)" as NSString
        if let image = cache.object(forKey: code) { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side = CGFloat(size)
        let image = UIGraphicsImageRenderer(size: CGSize(width: side,height: side), format: format).image { output in
            let c = output.cgContext
            c.scaleBy(x: side, y: side)
            let a = UIColor(hue: key.hue, saturation: 0.7, brightness: 0.32, alpha: 1)
            let b = UIColor(hue: (key.hue + 0.11).truncatingRemainder(dividingBy: 1),
                            saturation: 0.64, brightness: 0.78, alpha: 1)
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: [a.cgColor,b.cgColor] as CFArray, locations: nil) {
                c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1,y: 1), options: [])
            }
            c.setLineWidth(0.004)
            c.setStrokeColor(UIColor.white.withAlphaComponent(0.18).cgColor)
            for i in 0..<8 {
                let r = 0.35 + Double(i) * 0.052
                c.strokeEllipse(in: CGRect(x: 0.5 - r,y: 0.5 - r,width: 2*r,height: 2*r))
            }
            c.setLineCap(.round)
            c.setLineWidth(0.045)
            c.setStrokeColor(UIColor.white.cgColor)
            for (i,h) in [0.10,0.23,0.40,0.23,0.10].enumerated() {
                let x = 0.30 + Double(i) * 0.10
                c.move(to: CGPoint(x: x, y: 0.5 - h/2))
                c.addLine(to: CGPoint(x: x, y: 0.5 + h/2))
                c.strokePath()
            }
        }
        cache.setObject(image, forKey: code, cost: size * size * 4)
        return image
    }

    func image(_ key: ArtworkKey, pixels: Int) async -> UIImage {
        guard let url = key.url else { return fallback(key, size: min(pixels, 640)) }
        let code = "\(key.id)-\(key.revision?.uuidString ?? "base")-\(pixels)"
        if let image = cache.object(forKey: code as NSString) { return image }
        let task = inFlight[code] ?? Task.detached(priority: .utility) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        inFlight[code] = task
        let decoded = await task.value
        inFlight[code] = nil
        guard let decoded else { return fallback(key, size: min(pixels,640)) }
        let result = UIImage(cgImage: decoded)
        cache.setObject(result, forKey: code as NSString, cost: decoded.bytesPerRow * decoded.height)
        return result
    }
}

struct Cover: View {
    @Environment(PlaybackCoordinator.self) private var player
    let track: Track
    let size: CGFloat
    @State private var loaded: ArtworkKey?
    @State private var image: UIImage?

    var body: some View {
        let key = player.library.artKey(track)
        Group {
            if let image, loaded == key {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color(hue: key.hue, saturation: 0.65, brightness: 0.45)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size < 100 ? 8 : (size < 200 ? 14 : ResonanceDesign.corner), style: .continuous))
        .accessibilityHidden(true)
        .task(id: key) {
            let result = await player.library.artwork.image(key, pixels: size < 100 ? 160 : (size <= 200 ? 512 : 960))
            guard !Task.isCancelled else { return }
            image = result
            loaded = key
        }.onDisappear { image = nil; loaded = nil }
    }
}

func clockText(_ seconds: Double) -> String {
    let value = Int(max(0, min(seconds, 1e10)))
    return String(format: "%d:%02d", value / 60, value % 60)
}

struct TrackDetails: View {
    @State private var gain = GainTags()
    let track: Track
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                LabeledContent("歌曲", value: track.title)
                LabeledContent("歌手", value: track.performer)
                LabeledContent("专辑", value: track.record)
                let fields = player.library.values(track)
                LabeledContent("专辑歌手", value: fields.albumArtist.isEmpty ? "未知" : fields.albumArtist)
                LabeledContent("流派", value: fields.genre.isEmpty ? "未知" : fields.genre)
                if let profile = player.library.profiles[track.id] {
                    LabeledContent("声道数", value: profile.channels.map(String.init) ?? "未知")
                    LabeledContent("标签", value: profile.edits != nil ? "含手动编辑" :
                        (profile.taggedTitle ? "内嵌标题" : "文件名回退"))
                } else { Text("旧版记录 · 可重新扫描").foregroundStyle(.secondary) }
                LabeledContent("年份", value: track.year.map { String($0) } ?? "未知")
                LabeledContent("音轨", value: track.number.map { String($0) } ?? "未知")
                LabeledContent("时长", value: clockText(track.duration))
                LabeledContent("格式", value: (track.fileName as NSString).pathExtension.uppercased())
                LabeledContent("编码", value: track.codec ?? "未知")
                LabeledContent("采样率", value: track.sampleRate.map { "\($0.formatted()) Hz" } ?? "未知")
                let lossless = ["FLAC","PCM","ALAC"].contains(track.codec ?? "")
                let lossy = ["AAC","MP3","Opus","Vorbis"].contains(track.codec ?? "")
                LabeledContent("编码类别",value:lossless ? "无损" : lossy ? "有损" : "未知")
                LabeledContent("位深",value:lossless ? track.bitDepth.map { "\($0) bit" } ?? "未知" : "不适用或未知")
                LabeledContent("估算码率", value: track.bitRate.map { "\($0 / 1000) kbps" } ?? "未知")
                LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: track.bytes, countStyle: .file))
                if player.current?.id == track.id {
                    NavigationLink("当前信号链") { SignalChain(engine:player.engine) }
                }
                Section("响度与封装") { GainDetails(tags:gain) }
                Section("内嵌歌词") { Text(track.lyrics ?? "未知") }
            }.navigationTitle("歌曲信息")
                .task(id:track.id) {
                    let file = player.library.original(track)
                    gain = await Task.detached { LoudnessResult.read(file) }.value
                }
                .toolbar { Button("完成") { dismiss() }.accessibilityIdentifier("done-info") }
        }
    }
}
