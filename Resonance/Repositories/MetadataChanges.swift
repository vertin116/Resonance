import SwiftData
import Foundation
import Observation

extension LibraryRepository {
    func values(_ song: Track, original: Bool = false) -> SongFields {
        profiles[song.id]?.fields(song, original: original) ?? SongFields(song)
    }

    func edit(_ song: Track, fields: SongFields, jpeg: Data? = nil, restore: Bool = false) throws {
        guard fields.valid, song.modelContext === context else { throw MusicError.invalid }
        let profile = profiles[song.id] ?? TagProfile(song, stem: song.title)
        let dir = files.folder(song.id)
        let old = profile.cover
        var created: URL?
        do {
            try profile.change(fields, for: song)
            if restore { profile.cover = nil }
            if let jpeg {
                let target = dir.appendingPathComponent(UUID().uuidString + ".jpg")
                try jpeg.write(to: target, options: .atomic)
                created = target
                profile.cover = target.lastPathComponent
            }
            try commit(profile, song)
        } catch {
            context.rollback()
            if let created { try? FileManager.default.removeItem(at: created) }
            throw error
        }
        if let old, old != profile.cover, UUID(uuidString: String(old.dropLast(4))) != nil {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(old))
        }
    }

    private func commit(_ profile: TagProfile, _ song: Track) throws {
        if profile.modelContext == nil { context.insert(profile) }
        let fields = profile.fields(song)
        song.title = fields.title
        song.year = Int(fields.year)
        let name = fields.artist.isEmpty ? "未知歌手" : fields.artist
        let album = fields.album.isEmpty ? "未知专辑" : fields.album
        if song.performer != name || song.record != album {
            invalidateLookup()
            let oldArtist = song.artist
            let oldAlbum = song.album
            let artist = tracks.first { $0.performer == name }?.artist ?? Artist(name)
            if artist.modelContext == nil { context.insert(artist) }
            let record = artist.tracks.first { $0.record == album }?.album ?? Album(album, artist: artist)
            if record.modelContext == nil { context.insert(record) }
            song.artist = artist
            song.album = record
            if let oldAlbum, oldAlbum !== record, oldAlbum.tracks.isEmpty { context.delete(oldAlbum) }
            if let oldArtist, oldArtist !== artist, oldArtist.tracks.isEmpty { context.delete(oldArtist) }
        }
        try save()
        profiles[song.id] = profile
        revisions[song.id] = UUID()
    }

    @discardableResult func rescan(_ song: Track) async throws -> [String] {
        let id = song.id
        let stem = profiles[id]?.stem ?? song.title
        let dir = files.folder(id)
        let temporary = dir.appendingPathComponent(UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let tags = try await AudioTags.read(original(song), fallback: stem, artwork: temporary)
        try Task.checkCancellation()
        guard song.modelContext === context else { throw MusicError.missing }
        let profile = profiles[id] ?? TagProfile(song, stem: stem)
        let canFillLyrics = try lyrics.book(song).active == nil
        if tags.hasArt {
            try Data(contentsOf: temporary).write(to: dir.appendingPathComponent("cover.jpg"), options: .atomic)
            song.hasArt = true
        }
        profile.update(tags)
        song.duration = tags.duration
        song.codec = tags.codec ?? song.codec
        song.sampleRate = tags.rate ?? song.sampleRate
        song.bitRate = tags.bitRate ?? song.bitRate
        song.bitDepth = tags.bits ?? song.bitDepth
        song.number = tags.number ?? song.number
        if song.lyrics?.isEmpty != false, canFillLyrics { song.lyrics = tags.lyrics }
        try commit(profile, song)
        lyrics.revision[id] = UUID()
        var diagnostics = tags.issues
        if !tags.hasArt && diagnostics.isEmpty { diagnostics.append("未检出内嵌封面") }
        if tags.lyrics == nil && tags.issues.isEmpty { diagnostics.append("未检出内嵌歌词") }
        return diagnostics
    }
}

@MainActor @Observable final class MetadataScanner {
    var task: Task<Void, Never>?
    var completed = 0
    var total = 0
    var report = ""
    func run(_ tracks: [Track], player: PlaybackCoordinator) {
        guard task == nil, !tracks.isEmpty else { return }
        completed = 0
        total = tracks.count
        report = ""
        let entries = tracks.map { ($0.id,$0) }
        task = Task {
            defer { task = nil }
            var errors = [String]()
            var notes = [String]()
            var noArt = 0, noLyrics = 0
            for (id,song) in entries {
                if Task.isCancelled { break }
                if song.modelContext === player.library.context {
                    let name = song.title
                    do {
                        let issues = try await player.library.rescan(song)
                        for issue in issues {
                            switch issue {
                            case "未检出内嵌封面": noArt += 1
                            case "未检出内嵌歌词": noLyrics += 1
                            default: notes.append(name + " · " + issue)
                            }
                        }
                        if player.current?.id == id { player.publish() }
                    } catch {
                        if Task.isCancelled { break }
                        errors.append(name + " · " + error.localizedDescription)
                    }
                }
                completed += 1
                await Task.yield()
            }
            report = (Task.isCancelled ? "已取消" : "已完成") + " \(completed)/\(total)"
            report += "\n未检出内嵌封面 \(noArt) 首 · 未检出内嵌歌词 \(noLyrics) 首"
            if !notes.isEmpty { report += "\n标签警告 \(notes.count) 项\n" + notes.prefix(5).joined(separator:"\n") }
            if !errors.isEmpty { report += "，失败 \(errors.count) 首\n" + errors.prefix(5).joined(separator: "\n") }
        }
    }
}
