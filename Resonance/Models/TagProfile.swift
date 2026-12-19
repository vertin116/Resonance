import SwiftData
import Foundation

struct SongFields: Codable, Equatable, Sendable {
    var title: String
    var artist: String
    var album: String
    var albumArtist = ""
    var genre = ""
    var year = ""

    static var keys: [WritableKeyPath<Self,String>] {
        [\.title, \.artist, \.album, \.albumArtist, \.genre, \.year]
    }

    init(_ song: Track) {
        title = song.title
        artist = song.performer
        album = song.record
        year = song.year.map(String.init) ?? ""
    }

    init(_ tags: AudioTags) {
        title = tags.title
        artist = tags.artist
        album = tags.album
        year = tags.year.map(String.init) ?? ""
        genre = tags.genre ?? ""
        albumArtist = tags.albumArtist ?? ""
    }

    var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (year.isEmpty || (year.count == 4 && (1000...9999).contains(Int(year) ?? 0)))
    }
}

struct MetadataCandidate: Codable, Sendable, Identifiable {
    var id = UUID()
    let fields: SongFields
    let source: String
    var artwork: Data?
    var lyrics: String?
    var duration: Double?
    var release: UUID?
    var date: String?
    var score = 0
    var lyricType = ""
    var reason = ""
}

// Future providers return suggestions only. They never receive a writable model.
protocol MetadataProvider: Sendable {
    func candidates(for query: SongFields, duration: Double) async throws -> [MetadataCandidate]
}

enum FilenameHints {
    static func options(_ stem: String) -> [(String,String)] {
        let trimmed = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = trimmed.replacingOccurrences(
            of: #"(?i)(?:_H|[_ -]+(?:HQ|SQ|Hi-Res|320k(?:bps)?|无损|FLAC|Lossless)|\[(?:HQ|SQ|Hi-Res|320k(?:bps)?|无损|FLAC|Lossless)\])$"#,
            with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return [] }
        for separator in [" - ", "_"] {
            let pair = clean.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { continue }
            if pair[0].count <= 3 && pair[0].allSatisfy(\.isNumber) { return [(pair[1],"")] }
            return [(pair[1],pair[0]), (pair[0],pair[1])]
        }
        return clean != trimmed ? [(clean, "")] : []
    }
}

@Model final class TagProfile {
    @Attribute(.unique) var id: UUID
    var stem: String
    var raw: Data
    var edits: Data?
    var cover: String?
    var channels: Int?
    var taggedTitle = false
    var taggedArtist = false

    init(_ song: Track, stem: String) {
        id = song.id
        self.stem = stem
        raw = (try? JSONEncoder().encode(SongFields(song))) ?? Data()
    }

    func update(_ tags: AudioTags) {
        raw = (try? JSONEncoder().encode(SongFields(tags))) ?? raw
        taggedTitle = tags.embeddedTitle
        taggedArtist = tags.embeddedArtist
        channels = tags.channels
    }

    func fields(_ song: Track, original: Bool = false) -> SongFields {
        let decoder = JSONDecoder()
        var result = (try? decoder.decode(SongFields.self, from: raw)) ?? SongFields(song)
        if !original, let edits, let diff = try? decoder.decode([String:String].self, from: edits) {
            for (i,key) in SongFields.keys.enumerated() {
                if let text = diff[String(i)] { result[keyPath: key] = text }
            }
        }
        return result
    }

    func change(_ values: SongFields, for song: Track) throws {
        let base = fields(song, original: true)
        var diff = [String:String]()
        for (i,key) in SongFields.keys.enumerated() {
            let text = values[keyPath: key].trimmingCharacters(in: .whitespacesAndNewlines)
            if text != base[keyPath: key] { diff[String(i)] = text }
        }
        edits = diff.isEmpty ? nil : try JSONEncoder().encode(diff)
    }
}
