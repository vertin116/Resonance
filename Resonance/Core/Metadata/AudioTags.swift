import AVFoundation
import ImageIO
import UniformTypeIdentifiers

struct AudioTags: Sendable {
    var title: String
    var artist = "未知歌手"
    var album = "未知专辑"
    var duration: Double
    var codec: String?
    var rate: Double?
    var bits: Int?
    var bitRate: Int?
    var year: Int?
    var number: Int?
    var lyrics: String?
    var hasArt = false
    var channels: Int?
    var genre: String?
    var albumArtist: String?
    var embeddedTitle = false
    var embeddedArtist = false
    var issues = [String]()

    static func read(_ url: URL, fallback: String, artwork: URL? = nil) async throws -> Self {
        if ["wav","wave"].contains(url.pathExtension.lowercased()) {
            let input = try FileHandle(forReadingFrom:url)
            defer { try? input.close() }
            if try input.seekToEnd() < 44 { throw MusicError.invalid }
        }
        let extra = try ContainerTags.read(url)
        let target = artwork ?? url.deletingLastPathComponent().appendingPathComponent("cover.jpg")
        var tags: Self
        if extra.plainWave, let pcm = try? validatedPCM(url,fallback:fallback) {
            tags = pcm
        } else if let duration = extra.duration {
            try await OggPlayback.prepare(url, info: extra)
            tags = Self(title: fallback, duration: duration)
            tags.codec = extra.codec
            tags.rate = extra.rate.map { Double($0) }
            tags.bitRate = extra.nominal
        } else {
            tags = try await native(url, fallback: fallback, artwork: target)
        }
        if let title = extra["TITLE"] { tags.title = title; tags.embeddedTitle = true }
        if let artist = extra["ARTIST"] { tags.artist = artist; tags.embeddedArtist = true }
        tags.album = extra["ALBUM"] ?? tags.album
        tags.albumArtist = extra["ALBUMARTIST"] ?? tags.albumArtist
        tags.genre = extra["GENRE"] ?? tags.genre
        tags.year = (extra["DATE"] ?? extra["YEAR"]).flatMap { Int($0.prefix(4)) } ?? tags.year
        tags.number = extra["TRACKNUMBER"].flatMap { Int($0.prefix(while: { $0.isNumber })) } ?? tags.number
        tags.lyrics = extra["SYNCEDLYRICS"] ?? extra["LYRICS"] ?? extra["UNSYNCEDLYRICS"] ?? tags.lyrics
        tags.bits = extra.bits ?? tags.bits
        tags.channels = extra.channels ?? tags.channels
        if let data = extra.picture {
            if thumbnail(data,at:target) { tags.hasArt = true }
            else { tags.issues.append("内嵌图片损坏或尺寸超限") }
        }
        if extra.malformedPicture { tags.issues.append("图片标签损坏") }
        if extra.malformedTag { tags.issues.append("标签损坏或不支持") }
        if extra.unsupportedSync { tags.issues.append("不支持此 SYLT 时间或内容类型") }
        if let raw = tags.lyrics, (try? LyricsParser.parse(raw)) == nil {
            tags.issues.append("内嵌歌词无法解析")
            tags.lyrics = nil
        }
        #if DEBUG
        print("[Metadata] title=\(tags.embeddedTitle) artist=\(tags.embeddedArtist) picture=\(tags.hasArt) ogg=\(extra.duration != nil)")
        #endif
        return tags
    }

    // ADTS has no MP4 edit list. AVFoundation's precise timing option trims
    // frames on short raw AAC streams. Keep the transport and scanner identical.
    static func asset(_ url: URL) -> AVURLAsset {
        if url.pathExtension.lowercased() == "aac" { return AVURLAsset(url: url) }
        return AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    }

    // RIFF INFO is already parsed. Containers with auxiliary metadata still use AVURLAsset.
    private static func validatedPCM(_ url:URL,fallback:String) throws -> Self {
        let file = try AVAudioFile(forReading:url)
        let format = file.fileFormat
        let desc = format.streamDescription.pointee
        guard desc.mFormatID == kAudioFormatLinearPCM, (1...2).contains(format.channelCount),
              (8000...192000).contains(format.sampleRate), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:1024)
        else { throw MusicError.invalid }
        try file.read(into:buffer,frameCount:1024)
        guard buffer.frameLength > 0 else { throw MusicError.broken }
        let rate = format.sampleRate
        return Self(title:fallback,duration:Double(file.length)/rate,codec:"PCM",rate:rate,
                    bits:Int(desc.mBitsPerChannel),bitRate:Int(rate)*Int(desc.mBytesPerFrame)*8,channels:Int(format.channelCount))
    }

    private static func native(_ url: URL, fallback: String, artwork: URL) async throws -> Self {
        let asset = Self.asset(url)
        if (try? await asset.load(.hasProtectedContent)) == true { throw MusicError.protectedFile }
        guard (try? await asset.load(.isPlayable)) == true else { throw MusicError.encoding }
        guard let duration = try? await asset.load(.duration).seconds,
              duration.isFinite, duration > 0,
              let track = try? await asset.loadTracks(withMediaType: .audio).first
        else { throw MusicError.broken }
        try probe(asset, track)
        var tags = Self(title: fallback, duration: duration)
        if let format = try? await track.load(.formatDescriptions).first,
           let audio = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            let code = audio.mFormatID
            if audio.mChannelsPerFrame > 0 { tags.channels = Int(audio.mChannelsPerFrame) }
            let names: [UInt32: String] = [kAudioFormatLinearPCM: "PCM", kAudioFormatFLAC: "FLAC",
                kAudioFormatAppleLossless: "ALAC", kAudioFormatMPEG4AAC: "AAC", kAudioFormatMPEGLayer3: "MP3"]
            let fourCC = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
            tags.codec = names[code] ?? String(bytes: fourCC, encoding: .ascii)
            if audio.mSampleRate.isFinite && audio.mSampleRate > 0 { tags.rate = audio.mSampleRate }
            if audio.mBitsPerChannel > 0 { tags.bits = Int(audio.mBitsPerChannel) }
        }
        if let rate = try? await track.load(.estimatedDataRate), rate.isFinite, rate > 0, rate < 1e10 {
            tags.bitRate = Int(rate.rounded())
        }
        tags.lyrics = try? await asset.load(.lyrics)
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            try Task.checkCancellation()
            if item.commonKey == .commonKeyArtwork {
                if let data = try? await item.load(.dataValue) {
                    if thumbnail(data,at:artwork) { tags.hasArt = true }
                    else { tags.issues.append("系统返回的图片无法解码") }
                }
                continue
            }
            guard let value = try? await item.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { continue }
            switch item.commonKey {
            case .commonKeyTitle: tags.title = value; tags.embeddedTitle = true
            case .commonKeyArtist: tags.artist = value; tags.embeddedArtist = true
            case .commonKeyAlbumName: tags.album = value
            case .commonKeyCreationDate: tags.year = Int(value.prefix(4))
            default: break
            }
        }
        for item in (try? await asset.load(.metadata)) ?? [] {
            let key = item.identifier?.rawValue.lowercased() ?? ""
            if key.hasSuffix("aart") || key.hasSuffix("tpe2") {
                tags.albumArtist = try? await item.load(.stringValue)
            } else if key.hasSuffix("gen") || key.hasSuffix("tcon") || key.hasSuffix("genre") {
                tags.genre = try? await item.load(.stringValue)
            } else if key.hasSuffix("trkn") || key.hasSuffix("trck") || key.hasSuffix("tracknumber") {
                if key.hasSuffix("trkn"), let data = try? await item.load(.dataValue), data.count >= 4 {
                    tags.number = Int(data[2]) * 256 + Int(data[3])
                } else if let value = try? await item.load(.stringValue) {
                    tags.number = Int(value.prefix(while: { $0.isNumber }))
                }
            } else if tags.year == nil, ["tyer", "tdrc", "day", "date"].contains(where: { key.hasSuffix($0) }),
                      let value = try? await item.load(.stringValue) {
                tags.year = Int(value.prefix(4))
            } else if tags.lyrics == nil, key.hasSuffix("uslt") || key.hasSuffix("lyr") {
                tags.lyrics = try? await item.load(.stringValue)
            }
        }
        return tags
    }

    static func probe(_ asset: AVAsset, _ track: AVAssetTrack) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        guard reader.canAdd(output) else { throw MusicError.invalid }
        reader.add(output)
        defer { reader.cancelReading() }
        guard reader.startReading(), let sample = output.copyNextSampleBuffer(),
              CMSampleBufferGetNumSamples(sample) > 0 else { throw MusicError.invalid }
    }

    static func thumbnail(_ data: Data, at url: URL) -> Bool {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 960, kCGImageSourceCreateThumbnailWithTransform: true]
        guard data.count <= 20 * 1024 * 1024, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...16384).contains(width), (1...16384).contains(height), width * height <= 64000000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }
}
