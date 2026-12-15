import Foundation
import CoreFoundation

enum LyricFailure: String, LocalizedError {
    case invalid = "歌词格式、时间轴或编码无效"
    case limit = "歌词超过大小或行数限制"
    case ambiguous = "未找到唯一同名歌曲，请从歌曲菜单关联"
    var errorDescription: String? { rawValue }
}

struct LyricsWord: Sendable, Equatable {
    var text: String
    var start: Double
    var end: Double?
    var inferredEnd = false
}

struct LyricsLine: Sendable {
    var text = ""
    var start: Double?
    var end: Double?
    var words: [LyricsWord] = []
    var translation = ""
    var pronunciation = ""
    var harmony = ""
    var harmonyWords: [LyricsWord] = []
    var singer = ""
}

struct LyricsDocument: Sendable {
    var lines: [LyricsLine]
    var disableEstimate = false
    var offset = 0.0 // Positive LRC offset advances the display.
    let id = UUID()
    var timed: Bool { lines.first?.start != nil }
    var lrc: String {
        var parts = offset == 0 ? [] : ["[offset:\(Int((offset * 1000).rounded()))]"]
        for line in lines {
            let ms = Int(((line.start ?? 0) * 1000).rounded())
            let stamp = line.start == nil ? "" : String(format: "[%02d:%02d.%03d]", ms/60000, ms/1000%60, ms%1000)
            parts.append(stamp + line.text)
            if !line.translation.isEmpty { parts.append(stamp + line.translation) }
        }
        return parts.joined(separator: "\n")
    }
}

enum LyricsSynchronizer {
    static func index(count: Int, at t: Double, start: (Int) -> Double?) -> Int? {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if let s = start(mid), s <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }

    static func line(_ doc: LyricsDocument, at time: Double) -> Int? {
        let t = time + doc.offset
        guard let i = index(count: doc.lines.count, at: t, start: { doc.lines[$0].start }),
              t < (doc.lines[i].end ?? .infinity) else { return nil }
        return i
    }

    static func word(_ line: LyricsLine, at t: Double) -> Int? {
        guard let i = index(count: line.words.count, at: t, start: { line.words[$0].start }),
              t < (line.words[i].end ?? .infinity) else { return nil }
        return i
    }
}

enum LyricsParser {
    static let maxBytes = 1_048_576
    static func decode(_ bytes: Data) throws -> String {
        guard bytes.count <= maxBytes else { throw LyricFailure.limit }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let bom = bytes.starts(with: [255,254]) || bytes.starts(with: [254,255])
        let string = bom ? String(data: bytes, encoding: .utf16) :
            (String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: gb))
        guard let string, !string.contains("\0"), !string.contains("\u{fffd}") else { throw LyricFailure.invalid }
        return string.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
    }

    static func time(_ text: String) throws -> Double {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), text.count <= 24 else { throw LyricFailure.invalid }
        var value = 0.0
        for (i,p) in parts.enumerated() {
            guard let n = Double(p), n.isFinite, n >= 0, (i == 0 || n < 60),
                  (i == parts.count-1 || Int(p) != nil) else { throw LyricFailure.invalid }
            value = value * 60 + n
        }
        guard value <= 86400 else { throw LyricFailure.invalid }
        return value
    }

    static func parse(_ raw: String) throws -> LyricsDocument {
        guard raw.utf8.count <= maxBytes else { throw LyricFailure.limit }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        if text.hasPrefix("<") && text.dropFirst().first?.isNumber != true {
            return try TimedXML().read(text)
        }
        var plain = [LyricsLine](), lines = [LyricsLine]()
        var offset = 0.0
        var expanded = 0
        let rows = text.split(whereSeparator: \.isNewline)
        guard rows.count <= 10000 else { throw LyricFailure.limit }
        for row in rows {
            try Task.checkCancellation()
            guard row.utf8.count <= 16384 else { throw LyricFailure.limit }
            var rest = row.drop(while: { $0.isWhitespace })
            var stamps = [Double]()
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                if tag.lowercased().hasPrefix("offset:") {
                    guard let n = Double(tag.dropFirst(7)), abs(n) <= 600000 else { throw LyricFailure.invalid }
                    offset = n / 1000
                } else if tag.first?.isNumber == true && tag.contains(":") {
                    guard stamps.count < 64 else { throw LyricFailure.limit }
                    stamps.append(try time(tag))
                } else if !tag.contains(":") { break }
                rest = rest[rest.index(after: close)...]
            }
            if stamps.isEmpty, rest.first == "<", let close = rest.firstIndex(of: ">") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                if tag.first?.isNumber == true && tag.contains(":") { stamps.append(try time(tag)) }
            }
            let body = String(rest).trimmingCharacters(in: .whitespaces)
            expanded += body.utf8.count * max(1,stamps.count)
            guard expanded <= 2 * maxBytes else { throw LyricFailure.limit }
            if stamps.isEmpty {
                if !body.isEmpty { plain.append(LyricsLine(text: body)) }
                continue
            }
            guard lines.count + stamps.count <= 10000 else { throw LyricFailure.limit }
            var line = LyricsLine(text: body)
            if body.contains("<") {
                var part = body[...], current = stamps[0], words = [LyricsWord]()
                while let left = part.firstIndex(of: "<"), let right = part[left...].firstIndex(of: ">") {
                    let tag = String(part[part.index(after: left)..<right])
                    guard tag.contains(":"), tag.first?.isNumber == true else { break }
                    let next = try time(tag)
                    guard next >= current, words.count < 512 else { throw LyricFailure.invalid }
                    if left != part.startIndex {
                        words.append(LyricsWord(text: String(part[..<left]), start: current, end: next))
                    }
                    current = next
                    part = part[part.index(after: right)...]
                }
                if !part.isEmpty { words.append(LyricsWord(text: String(part), start: current)) }
                if !words.isEmpty, part.count < body.count {
                    line.words = words
                    line.text = words.map(\.text).joined()
                    line.end = words.last?.end
                }
            }
            for stamp in stamps {
                var copy = line
                copy.start = stamp
                let delta = stamp - stamps[0]
                if delta != 0 {
                    copy.words = line.words.map { LyricsWord(text: $0.text, start: $0.start + delta, end: $0.end.map { $0 + delta }) }
                    copy.end = line.end.map { $0 + delta }
                }
                lines.append(copy)
            }
        }
        return try finish(lines.isEmpty ? plain : lines, offset)
    }

    static func finish(_ input: [LyricsLine], _ offset: Double) throws -> LyricsDocument {
        guard !input.isEmpty, input.count <= 10000 else { throw LyricFailure.invalid }
        if input.allSatisfy({ $0.start == nil }) { return LyricsDocument(lines: input, offset: offset) }
        var rows = [LyricsLine]()
        for line in input.sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) }) {
            guard let start = line.start, (line.end ?? .infinity) >= start else { throw LyricFailure.invalid }
            if let prev = rows.last, prev.start == start, !prev.text.isEmpty {
                if prev.singer != line.singer {
                    rows[rows.count-1].harmony = line.text
                    rows[rows.count-1].harmonyWords = line.words
                    if let a = prev.end, let b = line.end { rows[rows.count-1].end = max(a,b) }
                }
                else if prev.translation.isEmpty { rows[rows.count-1].translation = line.text }
                else { rows[rows.count-1].pronunciation = line.text }
            } else { rows.append(line) }
        }
        for i in rows.indices {
            if rows[i].end == nil && i+1 < rows.count { rows[i].end = rows[i+1].start }
            if let last = rows[i].words.indices.last, rows[i].words[last].end == nil {
                let end = rows[i].end
                rows[i].words[last].inferredEnd = true
                rows[i].words[last].end = end
            }
        }
        return LyricsDocument(lines: rows, offset: offset)
    }
}
