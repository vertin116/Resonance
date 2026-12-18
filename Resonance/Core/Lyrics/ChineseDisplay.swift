import Foundation

enum ChineseDisplay: String, CaseIterable, Sendable {
    case simplified = "简体中文", traditional = "繁体中文", original = "保留原文"
    static let key = "chineseDisplay"
    static var preference: Self { Self(rawValue:UserDefaults.standard.string(forKey:key) ?? "") ?? .simplified }

    private func kana(_ value:String) -> Bool {
        value.unicodeScalars.contains { (0x3040...0x30ff).contains($0.value) || (0xff66...0xff9f).contains($0.value) }
    }
    func text(_ value:String) -> String {
        guard self != .original, !kana(value),
              value.unicodeScalars.contains(where:{ (0x3400...0x9fff).contains($0.value) }) else { return value }
        return value.applyingTransform(StringTransform("Traditional-Simplified"),reverse:self == .traditional) ?? value
    }

    func project(_ source:LyricsDocument) -> LyricsDocument {
        guard self != .original else { return source }
        let japanese = source.lines.contains { kana($0.text) || kana($0.harmony) }
        var result = source
        func convert(_ raw:String,_ words:[LyricsWord]) -> (String,[LyricsWord]) {
            let output = text(raw)
            guard !words.isEmpty, output != raw else { return (output,words) }
            // Never attach a timestamp to a different token if segmentation changed.
            guard words.map(\.text).joined() == raw else { return (raw,words) }
            var mapped = words
            for i in words.indices {
                let part = text(words[i].text)
                guard part.count == words[i].text.count else { return (raw,words) }
                mapped[i].text = part
            }
            return mapped.map(\.text).joined() == output ? (output,mapped) : (raw,words)
        }
        for i in source.lines.indices {
            if Task.isCancelled { return source }
            var line = source.lines[i]
            if !japanese {
                (line.text,line.words) = convert(line.text,line.words)
                (line.harmony,line.harmonyWords) = convert(line.harmony,line.harmonyWords)
            }
            line.translation = text(line.translation)
            result.lines[i] = line
        }
        return result
    }
}
