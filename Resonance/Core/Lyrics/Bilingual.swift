import Foundation
import CryptoKit
import NaturalLanguage

enum TranslationIssue: String, LocalizedError {
    case unidentified = "无法确定原文语言，请手动选择。"
    case same = "歌词已是目标语言，或没有需要补译的行。"
    case resources = "尚未下载语言资源。联网后点「下载并翻译」，在系统提示中确认。"
    case unsupported = "此设备不支持该语言组合，请更换语言或导入双语歌词。"
    case incomplete = "没有收到完整译文，已保留旧内容。请重试。"
    case mismatch = "译文与原文的行数或时间不同，请核对后再导入。"
    case simulator = "模拟器不支持 Apple 翻译，请在 iPhone 上使用。"
    var errorDescription: String? { rawValue }
}

struct TranslationKey: Codable, Sendable, Equatable {
    let song: UUID
    let version: UUID
    let checksum: String
    let target: String

    init(song: UUID, version: LyricVersion, target: String) {
        self.song = song
        self.version = version.id
        self.target = target
        checksum = SHA256.hash(data: Data(version.raw.utf8)).map { String(format:"%02x",$0) }.joined()
    }

    var file: String {
        let code = SHA256.hash(data:Data(target.utf8)).prefix(8).map { String(format:"%02x",$0) }.joined()
        return version.uuidString + "-" + checksum + "-" + code + ".json"
    }
}

struct TranslationRecord: Codable, Sendable {
    enum Origin: String, Codable, Sendable { case manual, apple, demonstration }
    let key: TranslationKey
    let source: String
    let origin: Origin
    let lines: [Int:String]
    var created = Date()
}

// Keep user corrections separate so purging machine output cannot delete them.
actor TranslationStore {
    private let files: MusicFiles
    init(files: MusicFiles) { self.files = files }

    private func url(_ key: TranslationKey, manual: Bool) -> URL {
        files.folder(key.song).appendingPathComponent((manual ? "edited-" : "machine-") + key.file)
    }

    func read(_ key: TranslationKey, manual: Bool) throws -> TranslationRecord? {
        let path = url(key,manual:manual)
        guard FileManager.default.fileExists(atPath:path.path) else { return nil }
        let value = try JSONDecoder().decode(TranslationRecord.self,from:Data(contentsOf:path))
        guard value.key == key, (value.origin == .manual) == manual else { throw TranslationIssue.mismatch }
        return value
    }

    func save(_ value: TranslationRecord) throws {
        try Task.checkCancellation()
        let data = try JSONEncoder().encode(value)
        guard data.count <= 4 * 1024 * 1024 else { throw LyricFailure.limit }
        try Task.checkCancellation()
        try data.write(to:url(value.key,manual:value.origin == .manual),
                       options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }

    func clearMachine(_ ids: [UUID]) throws {
        let fm = FileManager.default
        for id in ids {
            let folder = files.folder(id)
            guard fm.fileExists(atPath:folder.path),
                  folder.resolvingSymlinksInPath().standardizedFileURL.path == folder.standardizedFileURL.path else { continue }
            for url in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
                where url.lastPathComponent.hasPrefix("machine-") && url.pathExtension == "json" {
                try fm.removeItem(at:url)
            }
        }
    }
}

enum TranslationChoice: String, CaseIterable {
    case preferred = "按偏好补全", original = "仅歌词自带", machine = "仅机器译文", manual = "仅手动译文"
}

struct BilingualPage: Sendable {
    let key: TranslationKey
    let original: LyricsDocument
    let origin: LyricsSource
    var edits = [Int:String]()
    var machine: TranslationRecord?

    func display(_ choice: TranslationChoice, preferHuman: Bool) -> LyricsDocument {
        var doc = original
        for i in doc.lines.indices {
            let supplied = original.lines[i].translation
            let automatic = machine?.lines[i] ?? ""
            switch choice {
            case .manual: doc.lines[i].translation = edits[i] ?? ""
            case .original: break
            case .machine: doc.lines[i].translation = automatic
            case .preferred:
                let first = preferHuman ? supplied : automatic
                doc.lines[i].translation = edits[i] ?? (first.isEmpty ? (preferHuman ? automatic : supplied) : first)
            }
        }
        return doc
    }

    func importLines(_ imported: LyricsDocument) throws -> [Int:String] {
        guard imported.lines.count == original.lines.count else { throw TranslationIssue.mismatch }
        var values = edits
        for (i,row) in imported.lines.enumerated() {
            if let time = row.start {
                guard let expected = original.lines[i].start, abs(expected - time) < 0.05 else { throw TranslationIssue.mismatch }
            }
            let value = row.translation.isEmpty ? row.text : row.translation
            if !value.isEmpty { values[i] = value }
        }
        return values
    }
}

struct TranslationGroup: Sendable {
    let language: String
    var rows: [Int] = []
}

enum LyricLanguages {
    static func code(_ language: Locale.Language) -> String {
        let base = language.languageCode?.identifier ?? language.minimalIdentifier
        if base == "zh" { return language.script?.identifier == "Hant" ? "zh-Hant" : "zh-Hans" }
        return language.minimalIdentifier
    }

    static func label(_ code: String) -> String {
        Locale(identifier:"zh_CN").localizedString(forIdentifier:code) ?? code
    }

    static func detect(_ text: String) -> String? {
        guard let language = NLLanguageRecognizer.dominantLanguage(for:String(text.prefix(12000))),
              language != .undetermined else { return nil }
        return code(Locale.Language(identifier:language.rawValue))
    }

    // Recognize the song as a whole, then separate confidently different lines.
    static func groups(_ page: BilingualPage, override: String, replace: Bool) throws -> [TranslationGroup] {
        let lines = page.original.lines
        let primary = override.isEmpty ? detect(lines.prefix(180).map(\.text).joined(separator:"\n")) : override
        guard let primary else { throw TranslationIssue.unidentified }
        var result = [TranslationGroup]()
        let recognizer = NLLanguageRecognizer()
        for (i,row) in lines.enumerated() {
            try Task.checkCancellation()
            guard row.text.rangeOfCharacter(from:.letters) != nil, page.edits[i] == nil else { continue }
            if !replace && (!row.translation.isEmpty || page.machine?.lines[i] != nil) { continue }
            var source = primary
            if override.isEmpty && row.text.count >= 4 {
                recognizer.reset()
                recognizer.processString(row.text)
                if let (language,confidence) = recognizer.languageHypotheses(withMaximum:1).first,
                   language != .undetermined, confidence >= 0.80 {
                    source = code(Locale.Language(identifier:language.rawValue))
                }
            }
            if source == page.key.target { continue }
            if let j = result.firstIndex(where: { $0.language == source }) { result[j].rows.append(i) }
            else { result.append(TranslationGroup(language:source,rows:[i])) }
        }
        guard !result.isEmpty else { throw TranslationIssue.same }
        return result
    }
}

struct TranslationBatch: Identifiable, Sendable {
    let id = UUID()
    let key: TranslationKey
    let source: String
    let rows: [Int]
    let document: LyricsDocument
    let prepare: Bool

    func aligned(_ responses: [(String?,String)]) throws -> [Int:String] {
        try Task.checkCancellation()
        let expected = Set(rows)
        var result = [Int:String]()
        for (identifier,text) in responses {
            guard let identifier, let i = Int(identifier), expected.contains(i), result[i] == nil,
                  !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw TranslationIssue.incomplete }
            result[i] = text
        }
        guard result.count == rows.count else { throw TranslationIssue.incomplete }
        return result
    }
}
