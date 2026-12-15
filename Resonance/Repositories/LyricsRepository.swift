import Foundation
import Observation

enum LyricsSource: String, Codable, Sendable {
    case local = "本地文件", embedded = "内嵌", edited = "手动编辑", online = "LRCLIB"
}

struct LyricVersion: Identifiable, Codable, Sendable {
    var id = UUID()
    var name: String
    var source: LyricsSource
    var raw: String
    var adjustment = 0.0
    var created = Date()

    func document() throws -> LyricsDocument {
        var doc = try LyricsParser.parse(raw)
        doc.offset += adjustment
        return doc
    }
}

struct LyricsBook: Codable, Sendable {
    var schema = 1
    var versions = [LyricVersion]()
    var choice: UUID?
    var hideEmbedded = false
    var calibrations: [String:Calibration]?
    var active: LyricVersion? {
        if let chosen = versions.first(where: { $0.id == choice }) { return chosen }
        for source in [LyricsSource.edited,.local,.embedded,.online] {
            if let item = versions.last(where: { $0.source == source }) { return item }
        }
        return nil
    }
}

@MainActor @Observable final class LyricsRepository {
    private let files: MusicFiles
    var revision = [UUID: UUID]()
    let translations: TranslationStore
    init(files: MusicFiles) {
        self.files = files
        translations = TranslationStore(files: files)
    }
    private func path(_ id: UUID) -> URL { files.folder(id).appendingPathComponent("lyrics.json") }

    func book(_ song: Track) throws -> LyricsBook {
        let url = path(song.id)
        var book = LyricsBook()
        if FileManager.default.fileExists(atPath: url.path) {
            book = try JSONDecoder().decode(LyricsBook.self, from: Data(contentsOf: url))
            guard book.schema == 1 else { throw LyricFailure.invalid }
        }
        if let raw = song.lyrics, !raw.isEmpty, !book.hideEmbedded {
            book.versions.insert(LyricVersion(id: song.id, name: "音频内嵌", source: .embedded, raw: raw), at: 0)
        }
        return book
    }

    func write(_ book: LyricsBook, for song: Track) throws {
        var stored = book
        stored.versions.removeAll { $0.source == .embedded }
        guard stored.versions.count <= 32 else { throw LyricFailure.limit }
        let bytes = try JSONEncoder().encode(stored)
        guard bytes.count <= 8 * 1024 * 1024 else { throw LyricFailure.limit }
        try bytes.write(to: path(song.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        revision[song.id] = UUID()
    }

    func add(_ version: LyricVersion, to song: Track, select: Bool = true) throws {
        _ = try version.document()
        var data = try book(song)
        if !data.versions.contains(where: { $0.id == version.id }) { data.versions.append(version) }
        if select { data.choice = version.id }
        try write(data, for: song)
    }

    func remove(_ id: UUID, from song: Track) throws {
        var data = try book(song)
        if id == song.id { data.hideEmbedded = true }
        data.versions.removeAll { $0.id == id }
        if data.choice == id { data.choice = nil }
        try write(data, for: song)
    }

    nonisolated static func file(_ url: URL) async throws -> LyricVersion {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let raw = try LyricsParser.decode(handle.read(upToCount: LyricsParser.maxBytes + 1) ?? Data())
        try Task.checkCancellation()
        return LyricVersion(name: url.lastPathComponent, source: .local, raw: raw)
    }

    nonisolated static func isSidecar(_ url: URL) -> Bool {
        ["lrc","elrc","txt","ttml","xml"].contains(url.pathExtension.lowercased())
    }
}
