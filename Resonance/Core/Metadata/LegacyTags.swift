import Foundation

extension ContainerTags {
    static func legacy(_ bytes: Data) -> String? {
        let string = Data(bytes.prefix(while: { $0 != 0 }))
        return String(data: string, encoding: .utf8) ?? String(data: string, encoding: .isoLatin1)
    }

    mutating func wave(_ file: FileHandle) throws {
        let end = try file.seekToEnd()
        guard end >= 12 else { throw MusicError.invalid }
        try file.seek(toOffset:8)
        guard try file.exact(4) == Data("WAVE".utf8) else { throw MusicError.invalid }
        var audio = false, format = false, plain = true
        let names = ["INAM":"TITLE","IART":"ARTIST","IPRD":"ALBUM","ICRD":"DATE",
                     "IGNR":"GENRE","ITRK":"TRACKNUMBER"]
        for _ in 0..<1024 {
            guard try file.offset() + 8 <= end else { break }
            let key = String(decoding: try file.exact(4), as: UTF8.self)
            var size = TagCursor(try file.exact(4))
            let length = try size.int(4, little: true)
            let next = try file.offset() + UInt64(length + length % 2)
            guard next <= end else { plain = false; break }
            if key == "fmt ",length >= 16 {
                var fmt = TagCursor(try file.exact(2))
                format = try fmt.int(2,little:true) == 1
            } else if key == "data" { audio = length > 0 }
            else if !["JUNK","PAD ","FLLR","LIST","fact"].contains(key) { plain = false }
            if key.lowercased() == "id3 ", length <= Self.limit { readID3(try file.exact(length)) }
            if key == "LIST", length >= 4, length <= Self.limit,
               try file.exact(4) == Data("INFO".utf8) {
                var info = TagCursor(try file.exact(length - 4))
                for _ in 0..<512 {
                    if info.left < 8 { break }
                    let name = String(decoding: try info.take(4), as: UTF8.self)
                    let n = try info.int(4, little: true)
                    if n > info.left { break }
                    let data = try info.take(n)
                    if let field = names[name], let value = Self.legacy(data) { set(field, value) }
                    if n % 2 != 0 && info.left > 0 { _ = try info.take(1) }
                }
            } else if key == "LIST" { plain = false }
            try file.seek(toOffset: next)
        }
        let cursor = try file.offset()
        plainWave = plain && format && audio && cursor == end
    }

    mutating func aiff(_ file: FileHandle) throws {
        let end = try file.seekToEnd()
        try file.seek(toOffset:8)
        guard ["AIFF","AIFC"].contains(String(decoding:try file.exact(4),as:UTF8.self)) else { return }
        for _ in 0..<1024 {
            guard try file.offset() + 8 <= end else { break }
            let key = String(decoding:try file.exact(4),as:UTF8.self)
            var size = TagCursor(try file.exact(4))
            let n = try size.int(4)
            let next = try file.offset() + UInt64(n + n%2)
            guard next <= end else { malformedTag = true; break }
            if key == "ID3 ", n <= Self.limit { readID3(try file.exact(n)) }
            try file.seek(toOffset:next)
        }
    }

    mutating func readID3(_ data: Data) {
        guard data.count >= 10, data.starts(with:"ID3".utf8), [3,4].contains(data[3]),
              data[5] & 0xc0 == 0, let n = try? Self.syncSize(data[6..<10]),
              n <= Self.limit, n <= data.count - 10 else { malformedTag = true; return }
        do { try frames(data.subdata(in:10..<(10+n)),version:data[3]) }
        catch { malformedTag = true }
    }

    private static func syncSize(_ data: Data) throws -> Int {
        guard data.count == 4, data.allSatisfy({ $0 < 128 }) else { throw MusicError.invalid }
        return data.reduce(0) { $0 << 7 | Int($1) }
    }

    mutating func id3(_ file: FileHandle) throws {
        let end = try file.seekToEnd()
        if end >= 10 {
            try file.seek(toOffset: 0)
            let h = try file.exact(10)
            if h.starts(with: "ID3".utf8), [3,4].contains(h[3]), h[5] & 0xc0 == 0,
               let size = try? Self.syncSize(h[6..<10]), size <= Self.limit, size <= end - 10 {
                readID3(h + (try file.exact(size)))
            } else if h.starts(with:"ID3".utf8) { malformedTag = true
            }
        }
        if end >= 128 {
            try file.seek(toOffset: end - 128)
            let tag = try file.exact(128)
            guard tag.starts(with: "TAG".utf8) else { return }
            for (key, range) in [("TITLE",3..<33),("ARTIST",33..<63),("ALBUM",63..<93),("DATE",93..<97)] {
                if values[key] == nil, let value = Self.legacy(tag[range]) { set(key, value) }
            }
            if tag[125] == 0, tag[126] > 0, values["TRACKNUMBER"] == nil { set("TRACKNUMBER", String(tag[126])) }
        }
    }

    private mutating func frames(_ bytes: Data, version: UInt8) throws {
        var c = TagCursor(bytes)
        let names = ["TIT2":"TITLE","TPE1":"ARTIST","TPE2":"ALBUMARTIST","TALB":"ALBUM",
                     "TYER":"DATE","TDRC":"DATE","TCON":"GENRE","TRCK":"TRACKNUMBER"]
        let encodings: [String.Encoding] = [.isoLatin1, .utf16, .utf16BigEndian, .utf8]
        for _ in 0..<2048 {
            guard c.left >= 10 else { break }
            let id = String(decoding: try c.take(4), as: UTF8.self)
            let n = try version == 4 ? Self.syncSize(c.take(4)) : c.int(4)
            let flags = try c.int(2)
            guard n > 0, n <= c.left else { if n > c.left { malformedTag = true }; break }
            let body = try c.take(n)
            guard flags & 255 == 0, let marker = body.first, marker < 4 else { continue }
            let encoding = encodings[Int(marker)]
            if id == "TXXX", n < 4096, let text = String(data:body.dropFirst(),encoding:encoding) {
                let pair = text.split(separator:"\0",maxSplits:1)
                if pair.count == 2 { set(String(pair[0]),String(pair[1]).replacingOccurrences(of:"\u{feff}",with:"")) }
            } else if let field = names[id], n <= 262144,
               let string = String(data: body.dropFirst(), encoding: encoding) {
                for part in string.split(separator: "\0") { set(field, String(part)) }
            } else if id == "SYLT" {
                // Millisecond lyric frames only. Do not invent timing for MPEG frame counts.
                guard n >= 7, body[4] == 2, body[5] == 1 else { unsupportedSync = true; continue }
                let width = marker == 1 || marker == 2 ? 2 : 1
                var pos = 6
                func text() -> String? {
                    let start = pos
                    while pos + width <= n {
                        pos += width
                        if body[pos-width] == 0 && body[pos-1] == 0 {
                            if start == pos-width { return "" }
                            return String(data:body[start..<(pos-width)],encoding:encoding)
                        }
                    }
                    return nil
                }
                guard text() != nil else { malformedTag = true; continue }
                var rows = [String](), last = -1
                while pos < n && rows.count < 4096 {
                    guard let part = text(), pos + 4 <= n else { rows = []; break }
                    let ms = body[pos..<(pos+4)].reduce(0) { $0 * 256 + Int($1) }
                    pos += 4
                    guard ms >= last, ms < 6000000 else { rows = []; break }
                    last = ms
                    let value = part.trimmingCharacters(in:.whitespacesAndNewlines)
                    if !value.isEmpty { rows.append(String(format:"[%02d:%02d.%03d]",ms/60000,ms/1000%60,ms%1000) + value) }
                }
                if pos == n && !rows.isEmpty { set("SYNCEDLYRICS",rows.joined(separator:"\n")) }
                else { malformedTag = true }
            } else if id == "USLT" || id == "APIC" {
                var offset = 4
                if id == "APIC" {
                    guard let zero = body.dropFirst().firstIndex(of: 0), zero + 2 < n else { continue }
                    if picture != nil && body[zero + 1] != 3 { continue }
                    offset = zero + 2
                }
                let width = marker == 1 || marker == 2 ? 2 : 1
                while offset + width <= n {
                    if body[offset] == 0 && body[offset + width - 1] == 0 {
                        let rest = Data(body.dropFirst(offset + width))
                        if id == "APIC" { picture = rest }
                        else if let value = String(data: rest, encoding: encoding) { set("LYRICS", value) }
                        break
                    }
                    offset += width
                }
            }
        }
    }
}
