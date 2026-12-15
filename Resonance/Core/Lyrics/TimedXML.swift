import Foundation

// TTML clock times and absolute time offsets. No DTD, linked resources or style evaluation.
final class TimedXML: NSObject, XMLParserDelegate {
    private struct Span {
        var role: String
        var begin: Double?
        var end: Double?
        var text = ""
    }
    private var stack = [Span]()
    private var rows = [LyricsLine]()
    private var row: LyricsLine?
    private var depth = 0
    private var nodes = 0
    private var failed = false

    func read(_ source: String) throws -> LyricsDocument {
        guard !source.contains("<!"), !source.contains("\0") else { throw LyricFailure.invalid }
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        guard parser.parse(), !failed, depth == 0 else { throw LyricFailure.invalid }
        return try LyricsParser.finish(rows, 0)
    }

    private func clock(_ raw: String) throws -> Double {
        if raw.hasSuffix("ms") {
            guard let n = Double(raw.dropLast(2)), (0...86400000).contains(n) else { throw LyricFailure.invalid }
            return n/1000
        }
        for (suffix,factor) in [("h",3600.0),("m",60.0)] where raw.hasSuffix(suffix) {
            guard let value = Double(raw.dropLast()), (0...86400).contains(value*factor) else { throw LyricFailure.invalid }
            return value * factor
        }
        return try LyricsParser.time(raw.hasSuffix("s") ? String(raw.dropLast()) : raw)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes attrs: [String:String]) {
        depth += 1
        nodes += 1
        let tag = name.split(separator: ":").last
        do {
            guard depth <= 40, nodes < 60000, !Task.isCancelled, depth != 1 || tag == "tt"
            else { throw LyricFailure.limit }
            let start = try attrs["begin"].map(clock)
            var end = try attrs["end"].map(clock)
            if let start, let dur = attrs["dur"] { end = start + (try clock(dur)) }
            if let start, let end, end < start { throw LyricFailure.invalid }
            if tag == "p" {
                guard row == nil else { throw LyricFailure.invalid }
                row = LyricsLine(start: start, end: end, singer: attrs["ttm:agent"] ?? "")
            } else if tag == "span", row != nil {
                let role = attrs["ttm:role"] ?? stack.last?.role ?? ""
                stack.append(Span(role: role, begin: start, end: end))
            } else if tag == "br" { self.parser(parser, foundCharacters: "\n") }
        } catch { failed = true; parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        guard row != nil else { return }
        if let last = stack.indices.last { stack[last].text += text }
        else if !text.contains("\n") || text == "\n" { row?.text += text }
        else { row?.text += text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
        let tag = name.split(separator: ":").last
        if tag == "span", let s = stack.popLast(), !s.text.isEmpty {
            switch s.role {
            case "x-translation", "translation": row?.translation += s.text
            case "x-roman", "x-romanization", "x-transliteration": row?.pronunciation += s.text
            case "x-bg", "background":
                row?.harmony += s.text
                if let t = s.begin { row?.harmonyWords.append(LyricsWord(text:s.text,start:t,end:s.end)) }
            default:
                row?.text += s.text
                if let t = s.begin {
                    if row?.start == nil { row?.start = t }
                    if let last = row?.words.last, t < last.start { failed = true; parser.abortParsing(); return }
                    row?.words.append(LyricsWord(text: s.text, start: t, end: s.end))
                }
            }
        } else if tag == "p", var line = row {
            if line.words.count > 512 || line.text.utf8.count > 16384 { failed = true; parser.abortParsing(); return }
            if line.end == nil { line.end = line.words.last?.end }
            for i in line.words.indices where line.words[i].end == nil && i+1 < line.words.count {
                let next = line.words[i+1].start
                line.words[i].inferredEnd = true
                line.words[i].end = next
            }
            line.text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Keep untimed spaces between TTML spans, without inventing times for missing words.
            if !line.words.isEmpty, line.words.map(\.text).joined() != line.text {
                var suffix = line.text[...]
                var aligned = [LyricsWord]()
                for var word in line.words {
                    let token = word.text.trimmingCharacters(in:.whitespacesAndNewlines)
                    let spaces = suffix.prefix(while:{ $0.isWhitespace })
                    suffix = suffix.dropFirst(spaces.count)
                    guard !token.isEmpty, suffix.hasPrefix(token) else { break }
                    word.text = String(spaces) + token
                    aligned.append(word)
                    suffix = suffix.dropFirst(token.count)
                }
                if suffix.isEmpty && aligned.count == line.words.count { line.words = aligned }
            }
            if !line.text.isEmpty { rows.append(line) }
            row = nil
        }
    }
}
