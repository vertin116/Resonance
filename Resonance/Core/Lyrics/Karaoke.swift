import Foundation

enum Karaoke {
    enum Mode: String { case timed = "真实逐字", estimate = "估算逐字效果", line = "逐行" }

    static func timeline(_ line: LyricsLine, next: LyricsLine?, enabled: Bool, estimateAllowed: Bool) -> (Mode,[LyricsWord]) {
        guard enabled else { return (.line,[]) }
        if !line.words.isEmpty {
            guard line.words.map(\.text).joined() == line.text else { return (.line,[]) }
            return (.timed,line.words)
        }
        let words = estimateAllowed ? estimate(line,next:next) : []
        return words.isEmpty ? (.line,[]) : (.estimate,words)
    }

    // The most recently started singer anchors scrolling. Earlier explicit overlaps keep singing.
    static func voices(_ doc: LyricsDocument, at time: Double) -> [Int] {
        let t = time + doc.offset
        guard let last = LyricsSynchronizer.index(count:doc.lines.count,at:t,start:{ doc.lines[$0].start }) else { return [] }
        var result = [Int]()
        for i in stride(from:last,through:max(0,last-7),by:-1) {
            let row = doc.lines[i]
            if i != last && row.singer.isEmpty { continue }
            if t < (row.end ?? .infinity) { result.append(i) }
        }
        return result
    }

    static func estimate(_ line: LyricsLine, next: LyricsLine?) -> [LyricsWord] {
        guard line.words.isEmpty, let start = line.start, let stop = line.end ?? next?.start,
              (0.85...9).contains(stop-start), (2...180).contains(line.text.count),
              next?.text != line.text, line.text.rangeOfCharacter(from:.letters) != nil else { return [] }
        var tokens = [String]()
        var latin = false
        for c in line.text {
            let current = c.isASCII && (c.isLetter || c.isNumber || c == "'")
            if !tokens.isEmpty && (c.isWhitespace || c.isPunctuation || (current && latin)) {
                tokens[tokens.count-1].append(c)
            } else { tokens.append(String(c)) }
            latin = current
        }
        guard (2...64).contains(tokens.count), (0.075...1.45).contains((stop-start)/Double(tokens.count)) else { return [] }
        let labels = tokens.map { $0.lowercased().filter { $0.isLetter } }.filter { !$0.isEmpty }
        guard labels.count < 4 || Set(labels).count * 2 > labels.count,
              !line.text.contains("…"), !line.text.contains("..."),
              !line.text.contains("——"), (stop-start)/Double(tokens.count) >= 0.115 else { return [] }
        if labels.count >= 8 && labels.contains(where:{ $0.first?.isASCII == true }) &&
            labels.contains(where:{ $0.first?.isASCII == false }) { return [] }
        let weights = tokens.map { word in
            let letters = word.filter { $0.isLetter }
            let vowels = letters.lowercased().split(whereSeparator:{ !"aeiouy".contains($0) }).count
            let pause = word.contains(where:\.isPunctuation) ? 0.55 : 0
            return 1 + min(1.6,Double(letters.count)/8 + Double(vowels)*0.3) + pause
        }
        let unit = (stop-start) / weights.reduce(0,+)
        var t = start
        return tokens.indices.map { i in
            let begin = t
            t += unit * weights[i]
            return LyricsWord(text:tokens[i],start:begin,end:min(t,stop))
        }
    }

    static func progress(_ word: LyricsWord, at time: Double) -> Double {
        guard time >= word.start else { return 0 }
        guard let end = word.end, end > word.start else { return 1 }
        return min(1,(time-word.start)/(end-word.start))
    }

    static func longNote(_ word: LyricsWord, estimated: Bool) -> Bool {
        guard !estimated, !word.inferredEnd, let end = word.end, !word.text.trimmingCharacters(in:.whitespaces).isEmpty else { return false }
        return (1.15...3.8).contains(end-word.start)
    }

    static func pulse(_ fraction: Double) -> Double { sin(.pi * max(0,min(1,fraction))) }

    static func gap(_ doc: LyricsDocument, time: Double) -> Bool {
        let t = time + doc.offset
        let index = LyricsSynchronizer.index(count:doc.lines.count,at:t) { doc.lines[$0].start }
        let next = (index ?? -1) + 1
        guard doc.lines.indices.contains(next), let upcoming = doc.lines[next].start else { return false }
        let end = index.flatMap { doc.lines[$0].end } ?? 0
        return (index == nil || doc.lines[next-1].end != nil) && upcoming-end >= 3 && t >= end && t < upcoming
    }
}
