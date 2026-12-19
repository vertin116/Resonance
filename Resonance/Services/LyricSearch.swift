import Foundation

struct LyricQuery {
    let original: SongFields
    let clean: SongFields
    let artists: [String]
    let alternate: String

    static func tidy(_ input: String) -> String {
        let folded = input.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return folded.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? folded
    }

    static func singers(_ name: String) -> [String] {
        tidy(name).replacingOccurrences(of: #"(?i)\s+(?:feat\.?|ft\.?|featuring|x|and)\s+"#,
                                       with: "/", options: .regularExpression)
            .components(separatedBy: CharacterSet(charactersIn: "/&、,;|"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    init(_ input: SongFields) {
        original = input
        var fields = input
        fields.album = ""
        fields.artist = Self.tidy(input.artist)
        var title = Self.tidy(input.title)
        func strip(_ regex: String) {
            let value = title.replacingOccurrences(of: regex, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { title = value }
        }
        strip(#"^\d{1,3}(?:\s*[-._、]\s*|\s+)"#)
        strip(#"(?i)(?:(?:[\[(【](?:HQ|SQ|无损|高音质|FLAC|Hi-?Res|320k(?:bps)?|Lossless)[\])】]|[\s_-]+(?:HQ|SQ|无损|高音质|FLAC|Hi-?Res|320k(?:bps)?|Lossless)))+$"#)
        strip(#"(?i)(?:\s*[\[(【][^\])】]*(?:OST|原声|主题曲|插曲|片尾曲|现场|翻唱|live|cover|remix|DJ|伴奏|加速|慢速|acoustic)[^\])】]*[\])】]|\s*[-_ ]\s*(?:OST|游戏原声|Live|DJ|现场|翻唱|Remix)版?)+$"#)
        var other = ""
        if let open = title.firstIndex(of: "("), title.last == ")" {
            let left = Self.tidy(String(title[..<open]))
            let right = Self.tidy(String(title[title.index(after: open)...].dropLast()))
            if !left.isEmpty && !right.isEmpty {
                title = right
                fields.artist = left
                other = left
            }
        } else {
            let split = title.replacingOccurrences(of: #"\s*[-–—_]\s*"#, with: "|", options: .regularExpression)
                .components(separatedBy: "|")
            if split.count == 2 && split.allSatisfy({ !$0.isEmpty }) {
                let reversed = Discovery.normalize(split[1]) == Discovery.normalize(fields.artist)
                title = split[reversed ? 0 : 1]
                other = split[reversed ? 1 : 0]
                fields.artist = other
            }
        }
        fields.title = title
        clean = fields
        alternate = other
        artists = Array((Self.singers(fields.artist) + Self.singers(input.artist)).prefix(6))
    }

    var steps: [(String,[String:String])] {
        var result = [(String,[String:String])]()
        func add(_ label: String, _ title: String, _ artist: String = "", _ album: String = "", keyword: Bool = false) {
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            let params = keyword ? ["q":name] : ["track_name":name,"artist_name":artist,"album_name":album]
                .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !result.contains(where: { $0.1 == params }) else { return }
            result.append((label,params))
        }
        add("原始信息",original.title,original.artist,original.album)
        add("歌名与歌手",original.title,original.artist)
        if !original.artist.isEmpty { add("简化歌名",clean.title,Self.tidy(original.artist)) }
        add("候选歌手",clean.title,clean.artist)
        for artist in artists { add("单独歌手",clean.title,artist) }
        add("仅歌名",clean.title)
        add("原始歌名",original.title)
        add("通用关键词",clean.title,keyword:true)
        add("交换歌名与歌手",alternate,keyword:true)
        return result
    }
}

struct LyricsPipeline: LyricsProvider {
    struct Source: Sendable {
        let provider: any LyricsProvider
        var priority = 0
        var enabled = true
    }
    let sources: [Source]

    func lyrics(for query: SongFields, duration: Double) async throws -> [MetadataCandidate] {
        var failure: Error?
        for source in sources.filter(\.enabled).sorted(by: { $0.priority < $1.priority }) {
            try Task.checkCancellation()
            do {
                let hits = try await source.provider.lyrics(for: query, duration: duration)
                try Task.checkCancellation()
                var seen = Set<[String]>()
                let unique = hits.sorted { $0.score > $1.score }.filter {
                    seen.insert([Discovery.normalize($0.fields.title),Discovery.normalize($0.fields.artist),
                                 $0.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""]).inserted
                }
                if !unique.isEmpty { return unique }
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                failure = error
            }
        }
        if let failure { throw failure }
        guard sources.contains(where: \.enabled) else { throw SearchFailure.disabled }
        return []
    }
}

extension Discovery {
    private struct Hit: Decodable {
        let trackName, name, artistName, albumName, syncedLyrics, plainLyrics: String?
        let duration: Double?
    }

    static func lyricScore(_ item: MetadataCandidate, plan: LyricQuery, duration: Double, doc: LyricsDocument) -> Int {
        let title = normalize(item.fields.title)
        let target = normalize(plan.clean.title)
        var points = [target,normalize(plan.original.title)].contains(title) ? 40 :
            (title.contains(target) || target.contains(title) ? 30 : 0)
        let artist = normalize(item.fields.artist)
        if !artist.isEmpty && ResourceMatch.singers(item.fields.artist) == ResourceMatch.singers(plan.clean.artist) { points += 23 }
        else if !Set(LyricQuery.singers(item.fields.artist).map(normalize)).isDisjoint(with: plan.artists.map(normalize)) {
            points += 15
        } else if !artist.isEmpty && !plan.clean.artist.isEmpty { points -= 10 }
        if !plan.original.album.isEmpty && normalize(plan.original.album) == normalize(item.fields.album) { points += 7 }
        if let length = item.duration, duration > 0 {
            let delta = abs(length - duration)
            points += delta < 2 ? 18 : delta < 6 ? 10 : delta <= 12 ? 2 : -18
        }
        let original = normalize(plan.original.title)
        for group in [["live","现场"],["cover","翻唱"],["dj"],["remix","混音"],["伴奏","instrumental","纯音乐","純音樂","karaoke"],
                      ["加速","spedup","speedup"],["慢速","减速","slowed"],["acoustic"],["radioedit","剪辑","shortversion","tvsize"],["ost","原声"]] {
            if group.contains(where: { original.contains($0) }) != group.contains(where: { title.contains($0) }) {
                points -= 24
                break
            }
        }
        points += min(4,doc.lines.filter { !$0.text.isEmpty }.count / 4)
        if doc.timed && doc.lines.filter({ $0.start != nil }).count * 5 >= doc.lines.count * 4 { points += 4 }
        if doc.lines.contains(where: { !$0.words.isEmpty && $0.words.map(\.text).joined() == $0.text }) { points += 2 }
        let sample = doc.lines.prefix(5).map(\.text).joined()
        if !sample.isEmpty && ChineseDisplay.preference != .original && ChineseDisplay.preference.text(sample) != sample { points -= 1 }
        if doc.lines.contains(where: { !$0.translation.isEmpty }) { points += 2 }
        return min(100,max(0,points))
    }

    func lyrics(for query: SongFields, duration: Double) async throws -> [MetadataCandidate] {
        let plan = LyricQuery(query), steps = plan.steps
        var rejected = 0
        for (index,step) in steps.enumerated() {
            try Task.checkCancellation()
            await progress?("\(index+1)/\(steps.count) · \(step.0)")
            let target = try url("https://lrclib.net/api/search",step.1)
            let bytes = try await fetch(target,.lyrics)
            guard let hits = try? JSONDecoder().decode([Hit].self,from:bytes) else { throw SearchFailure.malformed }
            var items = [MetadataCandidate]()
            for hit in hits {
                try Task.checkCancellation()
                guard let title = hit.trackName ?? hit.name, !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
                else { rejected += 1; continue }
                let tags = AudioTags(title:title,artist:hit.artistName ?? "",album:hit.albumName ?? "",duration:0)
                var accepted = false
                for raw in [hit.syncedLyrics,hit.plainLyrics].compactMap({ $0 }) {
                    guard let doc = try? LyricsParser.parse(raw), doc.lines.contains(where: { !$0.text.isEmpty }) else { continue }
                    var item = MetadataCandidate(fields:SongFields(tags),source:"LRCLIB",lyrics:raw,duration:hit.duration)
                    item.lyricType = doc.lines.contains(where: { !$0.words.isEmpty }) ? "逐字" : doc.timed ? "逐行" : "纯文本"
                    if doc.lines.contains(where: { !$0.translation.isEmpty }) { item.lyricType += " · 翻译" }
                    if doc.lines.contains(where: { !$0.pronunciation.isEmpty }) { item.lyricType += " · 音译" }
                    item.score = Self.lyricScore(item,plan:plan,duration:duration,doc:doc)
                    item.reason = ResourceMatch.explain(item,query,duration)
                    items.append(item)
                    accepted = true
                    break
                }
                if !accepted { rejected += 1 }
            }
            try Task.checkCancellation()
            if !items.isEmpty { return items.sorted { $0.score > $1.score } }
        }
        if rejected > 0 { throw SearchFailure.filtered(rejected) }
        return []
    }
}
