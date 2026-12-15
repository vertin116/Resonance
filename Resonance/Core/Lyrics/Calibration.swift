import Foundation

struct Calibration: Codable, Equatable, Sendable {
    var advance = 0.0
    var scale = 1.0
    var shifts = [Int:Double]()
    var disableEstimate = false

    static func key(_ version: LyricVersion, song: UUID) -> String {
        version.id.uuidString + TranslationKey(song:song,version:version,target:"").checksum
    }

    mutating func fit(_ a: Double, _ b: Double, heardA: Double, heardB: Double) throws {
        let ratio = (heardB-heardA)/(b-a)
        let delta = a*ratio-heardA
        guard b-a >= 3, (0.95...1.05).contains(ratio), abs(delta) <= 120 else { throw LyricFailure.invalid }
        scale = ratio
        advance = delta
        shifts = [:]
    }

    func apply(_ source: LyricsDocument) throws -> LyricsDocument {
        guard (0.95...1.05).contains(scale), abs(advance) <= 120 else { throw LyricFailure.invalid }
        var result = source
        result.offset = source.offset * scale + advance
        result.disableEstimate = disableEstimate
        var previous = -Double.infinity
        for i in source.lines.indices {
            var line = source.lines[i]
            let shift = shifts[i] ?? 0
            func map(_ t: Double) -> Double { t * scale + shift }
            func move(_ w: LyricsWord) -> LyricsWord {
                var word = w
                word.start = map(w.start)
                word.end = w.end.map(map)
                return word
            }
            guard let start = line.start, abs(shift) <= 86400, map(start) > previous else { throw LyricFailure.invalid }
            previous = map(start)
            line.start = previous
            line.end = line.end.map(map)
            if i+1 < source.lines.count, source.lines[i].end == source.lines[i+1].start,
               let next = source.lines[i+1].start, line.words.isEmpty {
                line.end = next * scale + (shifts[i+1] ?? 0)
            }
            line.words = line.words.map(move)
            line.harmonyWords = line.harmonyWords.map(move)
            result.lines[i] = line
        }
        return result
    }
}

extension LyricsDocument {
    func timedExport() throws -> String {
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
                .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
        }
        func stamps(_ start: Double?, _ end: Double?) throws -> String {
            guard let start, start >= offset else { throw LyricFailure.invalid }
            return " begin=\"\(start-offset)s\"" + (end.map { " end=\"\($0-offset)s\"" } ?? "")
        }
        func spans(_ text: String,_ words: [LyricsWord],_ role: String = "") throws -> String {
            guard !text.isEmpty else { return "" }
            let attr = role.isEmpty ? "" : " ttm:role=\"\(role)\""
            if words.isEmpty { return "<span\(attr)>\(escaped(text))</span>" }
            guard words.map(\.text).joined() == text else { throw LyricFailure.invalid }
            return try words.map { "<span\(attr)\(try stamps($0.start,$0.end))>\(escaped($0.text))</span>" }.joined()
        }
        var xml = "<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:ttm=\"http://www.w3.org/ns/ttml#metadata\"><body><div>"
        for row in lines {
            xml += "<p\(try stamps(row.start,row.end)) ttm:agent=\"\(escaped(row.singer))\">"
            xml += try spans(row.text,row.words)
            xml += try spans(row.harmony,row.harmonyWords,"x-bg")
            xml += try spans(row.translation,[],"x-translation")
            xml += try spans(row.pronunciation,[],"x-roman") + "</p>"
        }
        xml += "</div></body></tt>"
        _ = try LyricsParser.parse(xml)
        return xml
    }
}
