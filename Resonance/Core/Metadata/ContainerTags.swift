import Foundation

// Bounded cursors for untrusted lengths. All offsets are relative to the current block.
struct TagCursor {
    let data: Data
    var offset = 0
    var left: Int { data.count - offset }
    init(_ data: Data) { self.data = data }

    mutating func take(_ length: Int) throws -> Data {
        guard length >= 0, length <= left else { throw MusicError.invalid }
        let start = data.startIndex + offset
        offset += length
        return data.subdata(in: start..<(start + length))
    }

    mutating func int(_ length: Int, little: Bool = false) throws -> Int {
        let bytes = try take(length)
        return (little ? Array(bytes.reversed()) : Array(bytes)).reduce(0) { $0 << 8 | Int($1) }
    }

    mutating func block(little: Bool = false) throws -> Data {
        let count = try int(4, little: little)
        return try take(count)
    }
}

struct ContainerTags {
    var values: [String: [String]] = [:]
    var plainWave = false
    var picture: Data?
    var malformedPicture = false
    var malformedTag = false
    var unsupportedSync = false
    mutating func parsePicture(_ data: Data?) {
        guard let data else { malformedPicture = true; return }
        do { try readPicture(data) } catch { malformedPicture = true }
    }
    var codec: String?
    var channels: Int?
    var rate: Int?
    var nominal: Int?
    var duration: Double?
    var bits: Int?
    static let limit = 12 * 1024 * 1024

    mutating func set(_ name: String, _ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard !value.isEmpty, value.utf8.count <= 256 * 1024 else { return }
        let key = name.uppercased().replacingOccurrences(of: " ", with: "")
        guard ["TITLE","ARTIST","ALBUM","ALBUMARTIST","GENRE","DATE","TRACKNUMBER",
               "LYRICS","SYNCEDLYRICS","UNSYNCEDLYRICS","YEAR","REPLAYGAIN_TRACK_GAIN","REPLAYGAIN_ALBUM_GAIN",
               "REPLAYGAIN_TRACK_PEAK","REPLAYGAIN_ALBUM_PEAK","R128_TRACK_GAIN","R128_ALBUM_GAIN"].contains(key),
              (values[key]?.count ?? 0) < 32, values[key]?.contains(value) != true else { return }
        values[key, default: []].append(value)
    }

    subscript(_ key: String) -> String? { values[key]?.joined(separator: " / ") }

    mutating func comments(_ bytes: Data) throws {
        guard bytes.count <= Self.limit else { throw MusicError.invalid }
        var c = TagCursor(bytes)
        _ = try c.block(little: true)
        let count = try c.int(4, little: true)
        guard count <= 4096 else { throw MusicError.invalid }
        for _ in 0..<count {
            let pair = try c.block(little: true)
            guard let split = pair.firstIndex(of: 61), split < 80,
                  let key = String(data: pair[..<split], encoding: .ascii)?.uppercased() else { continue }
            let value = pair.dropFirst(split + 1)
            if key == "METADATA_BLOCK_PICTURE" {
                parsePicture(Data(base64Encoded: Data(value)))
            } else if key == "COVERART" && picture == nil {
                picture = Data(base64Encoded: Data(value))
                if picture == nil { malformedPicture = true }
            } else if value.count <= 256 * 1024, let string = String(data: value, encoding: .utf8) {
                set(key, string)
            }
        }
    }

    mutating func readPicture(_ bytes: Data) throws {
        var c = TagCursor(bytes)
        let kind = try c.int(4)
        let mime = try c.block()
        guard mime != Data("-->".utf8), kind == 3 || picture == nil else { return }
        _ = try c.block()
        _ = try c.take(16)
        let image = try c.block()
        if !image.isEmpty && image.count <= Self.limit { picture = image }
    }

    static func read(_ url: URL) throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let magic = try file.exact(4)
        try file.seek(toOffset: 0)
        var result = Self()
        switch String(decoding: magic, as: UTF8.self) {
        case "OggS": try result.ogg(file)
        case "fLaC": try result.flac(file)
        case "FORM": try result.aiff(file)
        case "RIFF": try result.wave(file)
        default:
            if magic.starts(with: "ID3".utf8) || url.pathExtension.lowercased() == "mp3" {
                try result.id3(file)
            }
        }
        return result
    }

    private mutating func ogg(_ file: FileHandle) throws {
        var serial: Int?
        var packet = Data()
        var number = 0
        var skip = 0
        var packetSize = 0
        for _ in 0..<1_000_000 {
            try Task.checkCancellation()
            var page = TagCursor(try file.exact(27))
            guard try page.take(5) == Data([79,103,103,83,0]) else { throw MusicError.invalid }
            let flags = try page.int(1)
            let granule = try page.int(8, little: true)
            let stream = try page.int(4, little: true)
            if serial == nil { serial = stream }
            guard serial == stream else { throw MusicError.invalid }
            _ = try page.take(8)
            let sizes = try file.exact(page.int(1))
            let body = try file.exact(sizes.reduce(0) { $0 + Int($1) })
            var offset = 0
            for size in sizes {
                let end = offset + Int(size)
                packetSize += Int(size)
                guard packetSize <= Self.limit else { throw MusicError.invalid }
                if number < 2 { packet.append(body[offset..<end]) }
                offset = end
                guard size < 255 else { continue }
                if number == 0 {
                    var head = TagCursor(packet)
                    if packet.starts(with: "OpusHead".utf8) {
                        _ = try head.take(9)
                        channels = try head.int(1)
                        skip = try head.int(2, little: true)
                        codec = "Opus"
                        rate = 48000
                    } else {
                        guard packet.starts(with: [1] + Array("vorbis".utf8)) else { throw MusicError.invalid }
                        _ = try head.take(11)
                        channels = try head.int(1)
                        rate = try head.int(4, little: true)
                        _ = try head.take(4)
                        let bps = try head.int(4, little: true)
                        if (1...10_000_000).contains(bps) { nominal = bps }
                        codec = "Vorbis"
                    }
                } else if number == 1 {
                    let prefix = codec == "Opus" ? Array("OpusTags".utf8) : [3] + Array("vorbis".utf8)
                    guard packet.starts(with: prefix) else { throw MusicError.invalid }
                    try comments(Data(packet.dropFirst(prefix.count)))
                }
                if number < 2 { packet = Data() }
                number += 1
                packetSize = 0
            }
            if flags & 4 != 0 {
                guard number >= 3, packetSize == 0, granule > skip, let rate, rate > 0,
                      (try file.read(upToCount: 1) ?? Data()).isEmpty else { throw MusicError.invalid }
                duration = Double(granule - skip) / Double(rate)
                return
            }
        }
        throw MusicError.invalid
    }

    private mutating func flac(_ file: FileHandle) throws {
        try file.seek(toOffset: 4)
        var budget = 32 * 1024 * 1024
        for _ in 0..<512 {
            var header = TagCursor(try file.exact(4))
            let code = try header.int(1)
            let size = try header.int(3)
            budget -= size
            guard budget >= 0 else { throw MusicError.invalid }
            if size <= Self.limit && [0,4,6].contains(code & 127) {
                let block = try file.exact(size)
                switch code & 127 {
                case 4: do { try comments(block) } catch { malformedTag = true }
                case 6: parsePicture(block)
                default:
                    var c = TagCursor(block)
                    _ = try c.take(10)
                    let packed = try c.int(8)
                    bits = ((packed >> 36) & 31) + 1
                    channels = ((packed >> 41) & 7) + 1
                }
            } else { try file.seek(toOffset: file.offset() + UInt64(size)) }
            if code & 128 != 0 { return }
        }
        throw MusicError.invalid
    }
}

extension FileHandle {
    func exact(_ length: Int) throws -> Data {
        if length == 0 { return Data() }
        guard length > 0, length <= ContainerTags.limit, let data = try read(upToCount: length),
              data.count == length else { throw MusicError.invalid }
        return data
    }
}
