import Foundation
import SwiftData
import Observation

@MainActor @Observable final class LibraryRepository {
    let context: ModelContext
    var profiles: [UUID: TagProfile]
    let scanner = MetadataScanner()
    let batch = BatchSearch()
    @ObservationIgnored var sharedImages = [Data:URL]()
    let files: MusicFiles
    let lyrics: LyricsRepository
    let artwork = ArtworkStore()
    var revisions: [UUID: UUID] = [:]
    func artKey(_ song: Track) -> ArtworkKey {
        let custom = profiles[song.id]?.cover
        let url = files.folder(song.id).appendingPathComponent(custom ?? "cover.jpg")
        return ArtworkKey(id: song.id, url: song.hasArt || custom != nil ? url : nil, revision: revisions[song.id],
                          seed: song.title + "|" + song.performer + "|" + song.digest)
    }
    private(set) var tracks: [Track]
    private(set) var recent: [Track]
    private(set) var playlists: [Playlist]
    private let favorites: Playlist
    private(set) var liked: Set<UUID>
    private let snapshot: PlaybackState

    static var pointer: URL { URL.applicationSupportDirectory.appendingPathComponent("CurrentLibrary") }
    static func generation(_ id: UUID) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("Libraries").appendingPathComponent(id.uuidString)
    }
    convenience init() throws {
        if FileManager.default.fileExists(atPath:Self.pointer.path) {
            guard let id = UUID(uuidString:try String(contentsOf:Self.pointer,encoding:.utf8)),
                  FileManager.default.fileExists(atPath:Self.generation(id).appendingPathComponent("Music.store").path)
            else { throw TransferError.integrity }
            try self.init(directory:Self.generation(id))
        } else { try self.init(directory:.applicationSupportDirectory) }
    }

    init(directory: URL, transientStore: Bool = false) throws {
        let base = directory.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: LibraryV2.self)
        let config = transientStore
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            : ModelConfiguration(schema: schema, url: base.appendingPathComponent("Music.store"),
                                        cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, migrationPlan: LibraryMigration.self,
                                           configurations: [config])
        let db = ModelContext(container)
        db.autosaveEnabled = false
        context = db
        profiles = Dictionary(uniqueKeysWithValues: try db.fetch(FetchDescriptor<TagProfile>()).map { ($0.id, $0) })
        let storage = MusicFiles(root: base.appendingPathComponent("Media", isDirectory: true))
        files = storage
        lyrics = LyricsRepository(files: storage)
        let all = try db.fetch(FetchDescriptor<Track>(sortBy: [SortDescriptor(\.added, order: .reverse)]))
        tracks = all
        let lists = try db.fetch(FetchDescriptor<Playlist>(sortBy: [SortDescriptor(\.name)]))
        let reserved = UUID(uuidString: "3B8B0079-C403-4409-B221-949705078FA3")!
        let likes = lists.first { $0.id == reserved } ?? Playlist("我的收藏")
        if likes.modelContext == nil {
            likes.id = reserved
            db.insert(likes)
            try db.save()
        }
        favorites = likes
        liked = Set(likes.entries.compactMap { $0.track?.id })
        playlists = lists.filter { $0.id != reserved }
        var events = FetchDescriptor<PlaybackHistory>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        events.fetchLimit = 50
        var seen = Set<UUID>()
        recent = Array(try db.fetch(events).compactMap(\.track).filter { seen.insert($0.id).inserted }.prefix(10))
        if let saved = try db.fetch(FetchDescriptor<PlaybackState>()).first {
            snapshot = saved
        } else {
            let saved = PlaybackState()
            db.insert(saved)
            try db.save()
            snapshot = saved
        }
        try files.recover(live: Set(all.map(\.id)))
        batch.restore(self)
    }

    func audio(_ track: Track) -> URL {
        let source = original(track)
        let cache = OggPlayback.cache(source)
        return FileManager.default.fileExists(atPath: cache.path) ? cache : source
    }

    func original(_ track: Track) -> URL {
        files.folder(track.id).appendingPathComponent(track.fileName)
    }

    @discardableResult
    func add(_ source: URL, policy: DuplicatePolicy = .skip, progress: @Sendable (Double) async -> Void = { _ in }) async throws -> Track {
        let file = try await files.prepare(source, progress: progress)
        if Task.isCancelled { try? files.remove(file.id); throw CancellationError() }
        return try commitFiles([(source,file)],policy:policy)[0].get()
    }

    @ObservationIgnored private var lookup: ImportIndex?
    func invalidateLookup() { lookup = nil }
    #if DEBUG
    var failNextImport = false
    var commitSeconds = 0.0
    #endif

    // One uninterrupted MainActor turn. Only publish rows after SwiftData commits.
    func commitFiles(_ batch: [(URL,ImportedFile)], policy: DuplicatePolicy) -> [Result<Track,Error>] {
        let index = lookup ?? ImportIndex(tracks)
        lookup = index
        var inserted = [(Track,TagProfile)]()
        var results = [Result<Track,Error>]()
        for (source,file) in batch {
            let existing = index.digest[file.digest]
            if let existing, policy != .keep {
                defer { try? files.remove(file.id) }
                if policy == .skip { results.append(.failure(MusicError.duplicate)); continue }
                do {
                    let target = original(existing)
                    if FileManager.default.fileExists(atPath:target.path) {
                        _ = try FileManager.default.replaceItemAt(target,withItemAt:file.audio)
                    } else { try FileManager.default.moveItem(at:file.audio,to:target) }
                    results.append(.success(existing))
                } catch { results.append(.failure(error)) }
                continue
            }
            let artist = index.artists[file.tags.artist] ?? Artist(file.tags.artist)
            if artist.modelContext == nil { context.insert(artist) }
            let key = [file.tags.artist,file.tags.album]
            let album = index.albums[key] ?? Album(file.tags.album,artist:artist)
            if album.modelContext == nil { context.insert(album) }
            let track = Track(file,artist:artist,album:album)
            if existing != nil { track.digest += ":" + track.id.uuidString }
            context.insert(track)
            let profile = TagProfile(track,stem:source.deletingPathExtension().lastPathComponent)
            profile.update(file.tags)
            context.insert(profile)
            index.add(track)
            inserted.append((track,profile))
            results.append(.success(track))
        }
        guard !inserted.isEmpty else { return results }
        do {
            #if DEBUG
            if failNextImport { failNextImport = false; throw TransferError.space }
            let start = Date()
            #endif
            try context.save()
            #if DEBUG
            commitSeconds += Date().timeIntervalSince(start)
            #endif
            for (track,profile) in inserted { profiles[track.id] = profile }
            tracks.insert(contentsOf:inserted.reversed().map(\.0),at:0)
            return results
        } catch {
            let ids = inserted.map { $0.0.id }
            lookup = nil
            context.rollback()
            for id in ids { try? files.remove(id) }
            return batch.map { _ in .failure(error) }
        }
    }

    func delete(_ track: Track) throws {
        invalidateLookup()
        let id = track.id
        let remaining = tracks.filter { $0.id != id }
        let history = recent.filter { $0.id != id }
        if let album = track.album, album.tracks.count == 1 { context.delete(album) }
        if let artist = track.artist, artist.tracks.count == 1 { context.delete(artist) }
        if let profile = profiles[id] { context.delete(profile) }
        context.delete(track)
        try save()
        profiles[id] = nil
        revisions[id] = nil
        lyrics.revision[id] = nil
        tracks = remaining
        liked.remove(id)
        recent = history
        try files.remove(id)
    }

    func record(_ track: Track) throws {
        context.insert(PlaybackHistory(track))
        try save()
        recent = [track] + Array(recent.filter { $0.id != track.id }.prefix(9))
    }

    func restore() throws -> (MusicQueue, Double) {
        guard !snapshot.queue.isEmpty else { return (MusicQueue(), 0) }
        var queue = try JSONDecoder().decode(MusicQueue.self, from: snapshot.queue)
        let old = queue.current
        let map = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        queue.prune { id in
            guard let track = map[id] else { return false }
            return FileManager.default.fileExists(atPath: audio(track).path)
        }
        return (queue, old == queue.current ? snapshot.seconds : 0)
    }

    func checkpoint(_ queue: MusicQueue, seconds: Double, includeOrder:Bool = true) throws {
        if includeOrder { snapshot.queue = try JSONEncoder().encode(queue) }
        snapshot.seconds = seconds
        try save()
    }

    func favorite(_ song: Track) throws {
        let id = song.id
        if let entry = favorites.entries.first(where: { $0.track?.id == id }) {
            context.delete(entry)
            try save()
            liked.remove(id)
        } else {
            context.insert(LibraryV1.PlaylistEntry(song, in: favorites, at: favorites.entries.count))
            try save()
            liked.insert(id)
        }
    }

    func save() throws {
        do { try context.save() }
        catch { context.rollback(); throw error }
    }

    @discardableResult
    func create(_ name: String) throws -> Playlist {
        let list = Playlist(name)
        context.insert(list)
        try save()
        playlists.append(list)
        return list
    }

    func saveQueue(_ songs:[Track],name:String) throws {
        let list = Playlist(name)
        context.insert(list)
        for (i,song) in songs.enumerated() {
            context.insert(LibraryV1.PlaylistEntry(song,in:list,at:i))
        }
        try save()
        playlists.append(list)
    }

    func rename(_ list: Playlist, _ name: String) throws {
        list.name = name
        try save()
    }

    func coverURL(_ list: Playlist) -> URL {
        files.root.deletingLastPathComponent().appendingPathComponent(list.id.uuidString + ".jpg")
    }

    func removeList(_ list: Playlist) throws {
        let url = coverURL(list)
        let rest = playlists.filter { $0.id != list.id }
        context.delete(list)
        try save()
        playlists = rest
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func append(_ songs: [Track], to list: Playlist) throws {
        var ids = Set(list.entries.compactMap { $0.track?.id })
        var position = (list.entries.map(\.position).max() ?? -1) + 1
        for song in songs where ids.insert(song.id).inserted {
            context.insert(LibraryV1.PlaylistEntry(song, in: list, at: position))
            position += 1
        }
        try save()
    }

    func removeSongs(_ offsets: IndexSet, from list: Playlist) throws {
        let items = list.ordered
        for i in offsets where items.indices.contains(i) { context.delete(items[i]) }
        try save()
    }

    func reorder(_ items: [LibraryV1.PlaylistEntry]) throws {
        for (i, item) in items.enumerated() { item.position = i }
        try save()
    }
}

extension LibraryV1.Playlist {
    var ordered: [LibraryV1.PlaylistEntry] { entries.sorted { $0.position < $1.position } }
    var songs: [Track] { ordered.compactMap(\.track) }
}

extension LibraryV1.Track {
    var contentDigest: String { String(digest.prefix(64)) }
}

@MainActor private final class ImportIndex {
    var digest = [String:Track]()
    var artists = [String:Artist]()
    var albums = [[String]:Album]()
    init(_ songs: [Track]) { for song in songs.reversed() { add(song) } }
    func add(_ song: Track) {
        digest[song.contentDigest] = song
        artists[song.performer] = song.artist
        albums[[song.performer,song.record]] = song.album
    }
}
