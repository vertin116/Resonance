import AVFoundation

enum GainMode: String,Codable,CaseIterable { case off = "关闭", track = "单曲", album = "专辑" }

struct GainTags: Codable,Sendable {
    var track: Double?
    var album: Double?
    var peak: Double?
    var albumPeak: Double?
    var measured: Double?
    var container = "未知"
    init(_ tags: ContainerTags = ContainerTags()) {
        func numeric(_ key: String) -> Double? {
            guard let value = tags.values[key]?.first?.lowercased().replacingOccurrences(of:"db",with:""),
                  let x = Double(value.trimmingCharacters(in:.whitespaces)),x.isFinite else { return nil }
            return x
        }
        func gain(_ scope: String) -> Double? {
            // R128 fields are Q7.8 corrections relative to -23 LUFS, additional to OpusHead.
            if tags.codec == "Opus", let value = numeric("R128_"+scope+"_GAIN"),
               let q = Int16(exactly:value) { return Double(q)/256 + 5 }
            guard let value = numeric("REPLAYGAIN_"+scope+"_GAIN"), abs(value)<=60 else { return nil }
            return value
        }
        track = gain("TRACK")
        album = gain("ALBUM")
        peak = numeric("REPLAYGAIN_TRACK_PEAK").flatMap { $0 > 0 && $0 <= 32 ? $0 : nil }
        albumPeak = numeric("REPLAYGAIN_ALBUM_PEAK").flatMap { $0 > 0 && $0 <= 32 ? $0 : nil }
    }
    func correction(_ mode: GainMode, trim: Double, protect: Bool) -> Double {
        let useAlbum = mode == .album && album != nil
        guard mode != .off, let db = useAlbum ? album : track ?? measured.map({ -18-$0 }) else { return 0 }
        var gain = min(18,max(-60,db+trim))
        if protect, let p = useAlbum ? albumPeak ?? peak : peak { gain = min(gain,-20*log10(p)) }
        return gain
    }

    static func read(_ url: URL) -> GainTags {
        var tags = (try? ContainerTags.read(url)) ?? ContainerTags()
        var kind = "未知"
        if let f = try? FileHandle(forReadingFrom:url) {
            defer { try? f.close() }
            if let data = try? f.exact(12) {
                let prefix = String(decoding:data.prefix(4),as:UTF8.self)
                if data.dropFirst(4).starts(with:"ftyp".utf8) {
                    kind = "ISO BMFF"
                    try? f.seek(toOffset:0)
                    try? tags.freeform(f,until:f.seekToEnd(),start:0,depth:0)
                } else if ["fLaC","OggS","RIFF","FORM","caff"].contains(prefix) { kind = prefix }
                else if data.starts(with:"ID3".utf8) { kind = "ID3 标签流" }
            }
        }
        var result = GainTags(tags)
        result.container = kind
        return result
    }
}

extension ContainerTags {
    // Only descend into metadata atoms. Skip media payloads even if moov comes last.
    mutating func freeform(_ file: FileHandle,until end: UInt64,start: UInt64,depth: Int) throws {
        guard depth <= 6 else { return }
        var pos = start
        var name = ""
        for _ in 0..<2048 {
            guard pos<=end,end-pos>=8 else { return }
            try file.seek(toOffset:pos)
            var header = TagCursor(try file.exact(8))
            var n = try header.int(4)
            let type = String(decoding:try header.take(4),as:UTF8.self)
            var length = 8
            if n == 1 {
                var extra = TagCursor(try file.exact(8))
                n = try extra.int(8)
                length = 16
            }
            guard n>=length, UInt64(n)<=end-pos else { return }
            let payload = pos+UInt64(length)
            pos += UInt64(n)
            if ["moov","udta","meta","ilst","----"].contains(type) {
                try freeform(file,until:pos,start:payload+(type == "meta" ? 4 : 0),depth:depth+1)
            } else if n-length<512 && type == "name" {
                name = String(decoding:try file.exact(n-length).dropFirst(4),as:UTF8.self).uppercased()
            } else if type == "data", name.hasPrefix("REPLAYGAIN_"), n-length<512 {
                set(name,String(decoding:try file.exact(n-length).dropFirst(8),as:UTF8.self))
            }
        }
    }
}

// K weighting, 400 ms energy windows with 75% overlap, absolute and relative gates.
// One independent filter state per channel. This is a sample peak, not a true peak.
private struct KWeight {
    let shelf: (Double,Double,Double,Double,Double)
    let roll: (Double,Double)
    var a = 0.0, b = 0.0, c = 0.0, d = 0.0
    init(_ rate: Double) {
        let w = tan(.pi*1681.974450955533/rate)
        let h = pow(10.0,3.999843853973347/20)
        let mid = pow(h,0.4996667741545416)
        let t = w/0.7071752369554196
        let norm = 1+t+w*w
        shelf = ((h+mid*t+w*w)/norm,2*(w*w-h)/norm,(h-mid*t+w*w)/norm,2*(w*w-1)/norm,(1-t+w*w)/norm)
        let r = tan(.pi*38.13547087602444/rate)
        let u = r/0.5003270373238773
        roll = (2*(r*r-1)/(1+u+r*r),(1-u+r*r)/(1+u+r*r))
    }
    mutating func energy(_ x: Double) -> Double {
        let y = a+shelf.0*x
        a = b+shelf.1*x-shelf.3*y
        b = shelf.2*x-shelf.4*y
        let z = y+c
        c = d-2*y-roll.0*z
        d = y-roll.1*z
        return z*z
    }
}

struct LoudnessResult: Codable, Sendable {
    let lufs: Double
    let peak: Double

    static func cache(_ audio: URL) -> URL { audio.deletingLastPathComponent().appendingPathComponent("loudness.v1") }
    static func read(_ original: URL) -> GainTags {
        var result = GainTags.read(original)
        if let bytes = try? Data(contentsOf:cache(original)),let value = try? JSONDecoder().decode(Self.self,from:bytes) {
            result.measured = value.lufs
            if result.peak == nil { result.peak = value.peak }
        }
        return result
    }
    static func scan(_ file: URL) async throws -> Self {
        let audio = try AVAudioFile(forReading:file)
        let format = audio.processingFormat
        let channels = Int(format.channelCount)
        let rate = format.sampleRate
        guard (1...2).contains(channels),(8000...192000).contains(rate), Double(audio.length) <= rate*21600,
              let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(rate/10)) else { throw MusicError.invalid }
        var filters = Array(repeating:KWeight(rate),count:channels)
        var peak = 0.0, windows = [Double](), recent = [Double]()
        while audio.framePosition < audio.length {
            try Task.checkCancellation()
            try audio.read(into:buffer)
            guard buffer.frameLength == buffer.frameCapacity, let data = buffer.floatChannelData else { break }
            var sum = 0.0
            for ch in 0..<channels {
                var filter = filters[ch]
                for i in 0..<Int(buffer.frameLength) {
                    let x = Double(data[ch][i])
                    peak = max(peak,abs(x))
                    sum += filter.energy(x)
                }
                filters[ch] = filter
            }
            recent.append(sum/Double(buffer.frameLength))
            if recent.count == 4 {
                let power = recent.reduce(0,+)/4
                if power > pow(10,(-70.0+0.691)/10) { windows.append(power) }
                recent.removeFirst()
            }
        }
        guard !windows.isEmpty else { throw MusicError.invalid }
        let gate = windows.reduce(0,+)/Double(windows.count)/10
        let kept = windows.filter { $0 > gate }
        guard !kept.isEmpty else { throw MusicError.invalid }
        let value = Self(lufs:10*log10(kept.reduce(0,+)/Double(kept.count))-0.691,peak:peak)
        try Task.checkCancellation()
        try JSONEncoder().encode(value).write(to:cache(file),options:.atomic)
        return value
    }
}
