import Foundation
import SwiftData
import ZIPFoundation

struct LibraryArchive: Codable, Sendable {
    struct Song: Codable, Sendable {
        var id: UUID
        var hash, file, stem: String
        var tags: SongFields
        var raw: Data?
        var edits: Data?
        var custom: String?
        var embedded: String?
        var added: Date
        var favorite: Bool
        var history: [Date]
        var duration: Double
        var bytes: Int64
        var codec: String?
        var rate: Double?
        var bits: Int?
        var bitRate: Int?
        var number: Int?
        var channels: Int?
        var taggedTitle: Bool
        var taggedArtist: Bool
    }
    struct ListData: Codable, Sendable {
        var id: UUID
        var name: String
        var tracks: [UUID]
    }
    var schema = 1
    var app = "0.6.0"
    var created = Date()
    var full: Bool
    var songs: [Song]
    var playlists: [ListData]
    var settings: Data
    var checksums = [String:String]()
    static let preferences = [
        "appearance.v1","smartLists","lySize","lyWeight","lySpacing","lyOpacity","lyBlur","lyWord",
        "lyTranslation","lyRoman","lyFollow","lyOffset","lyBackground","lyMachine","lyHuman","lyTarget",
        "lyRatio","lyAlpha","lyTheme","lyEstimate","lyWave","lyGlow","lyWaveAmount","lyLift","lyZoom",
        "lyShake","lySpeed","lySoftness","lyInterval","lyTint","pcmLimit"
    ]

    @MainActor init(_ db: LibraryRepository, full: Bool) throws {
        self.full = full
        songs = db.tracks.map { song in
            let profile = db.profiles[song.id]
            return Song(id:song.id,hash:song.contentDigest,file:song.fileName,stem:profile?.stem ?? song.title,
                        tags:db.values(song),raw:profile?.raw,edits:profile?.edits,custom:profile?.cover,
                        embedded:song.lyrics,added:song.added,favorite:db.liked.contains(song.id),
                        history:song.history.map(\.date),duration:song.duration,bytes:song.bytes,
                        codec:song.codec,rate:song.sampleRate,bits:song.bitDepth,bitRate:song.bitRate,
                        number:song.number,channels:profile?.channels,taggedTitle:profile?.taggedTitle ?? false,
                        taggedArtist:profile?.taggedArtist ?? false)
        }
        playlists = db.playlists.map { ListData(id:$0.id,name:$0.name,tracks:$0.ordered.compactMap { $0.track?.id }) }
        var values = UserDefaults.standard.dictionaryRepresentation().filter { Self.preferences.contains($0.key) }
        for key in values.keys where !["smartLists","lyTarget","appearance.v1","lyTheme"].contains(key) {
            if values[key] is String { values[key] = UserDefaults.standard.bool(forKey:key) }
        }
        settings = try PropertyListSerialization.data(fromPropertyList:values,format:.binary,options:0)
    }

    static func extra(_ file: String) -> Bool {
        if ["cover.jpg","lyrics.json"].contains(file) { return true }
        if file.hasSuffix(".jpg") { return UUID(uuidString:String(file.dropLast(4))) != nil }
        return (file.hasPrefix("edited-") || file.hasPrefix("machine-")) && file.hasSuffix(".json")
    }

    func export(from files: MusicFiles, to zip: URL, progress: @Sendable (Double) async -> Void) async throws {
        var copy = self
        let archive = try Archive(url:zip,accessMode:.create)
        func add(_ url: URL, _ name: String) throws {
            try Task.checkCancellation()
            let props = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard props.isRegularFile == true, props.isSymbolicLink != true, let size = props.fileSize else { throw TransferError.path }
            let hash = try PackageFiles.hash(url)
            let handle = try FileHandle(forReadingFrom:url)
            defer { try? handle.close() }
            try archive.addEntry(with:name,type:.file,uncompressedSize:Int64(size),bufferSize:262144) { position,count in
                try Task.checkCancellation()
                try handle.seek(toOffset:UInt64(position))
                guard let data = try handle.read(upToCount:count), data.count == count else { throw TransferError.integrity }
                return data
            }
            copy.checksums[name] = hash
        }
        for (i,song) in songs.enumerated() {
            let folder = files.folder(song.id)
            let prefix = "Media/" + song.id.uuidString + "/"
            if full {
                try add(folder.appendingPathComponent(song.file),prefix+song.file)
                guard copy.checksums[prefix+song.file] == song.hash else { throw TransferError.integrity }
            }
            for url in try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
                let name = url.lastPathComponent
                if Self.extra(name) && (full || name.hasSuffix(".json")) { try add(url,prefix+name) }
            }
            await progress(Double(i+1)/Double(songs.count+1))
        }
        if full {
            for list in playlists {
                let name = list.id.uuidString+".jpg"
                let url = files.root.deletingLastPathComponent().appendingPathComponent(name)
                if FileManager.default.fileExists(atPath:url.path) { try add(url,"Lists/"+name) }
            }
        }
        let data = try JSONEncoder().encode(copy)
        guard data.count < 64*1024*1024 else { throw TransferError.size }
        try archive.addEntry(with:"manifest.json",type:.file,uncompressedSize:Int64(data.count)) { pos,count in
            data.subdata(in:Int(pos)..<(Int(pos)+count))
        }
        await progress(1)
    }

    static func preview(_ zip: URL, into folder: URL) async throws -> Self {
        let access = zip.startAccessingSecurityScopedResource()
        defer { if access { zip.stopAccessingSecurityScopedResource() } }
        let urls = try PackageFiles.unpack(zip,into:folder,backup:true)
        let index = folder.appendingPathComponent("manifest.json")
        guard (try index.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) < 64*1024*1024 else { throw TransferError.size }
        let result = try JSONDecoder().decode(Self.self,from:Data(contentsOf:index))
        try result.validate()
        guard urls.count == result.checksums.count + 1 else { throw TransferError.integrity }
        for (name,hash) in result.checksums {
            let url = try PackageFiles.destination(name,under:folder)
            guard try PackageFiles.hash(url) == hash else { throw TransferError.integrity }
        }
        return result
    }

    func validate() throws {
        let ids = Set(songs.map(\.id))
        guard schema == 1, ids.count == songs.count, Set(playlists.map(\.id)).count == playlists.count,
              playlists.allSatisfy({ Set($0.tracks).isSubset(of:ids) }) else { throw TransferError.integrity }
        for song in songs {
            guard song.file.range(of:#"^audio(\.[a-zA-Z0-9]{1,12})?$"#,options:.regularExpression) != nil,
                  song.hash.count == 64, song.hash.allSatisfy(\.isHexDigit),
                  song.duration.isFinite, song.duration > 0, song.duration < 1e9, song.tags.valid else { throw TransferError.integrity }
            if let cover = song.custom {
                guard cover.hasSuffix(".jpg"),UUID(uuidString:String(cover.dropLast(4))) != nil else { throw TransferError.path }
            }
            if full && checksums["Media/\(song.id.uuidString)/\(song.file)"] != song.hash { throw TransferError.integrity }
        }
        _ = try preferencesData()
    }

    func preferencesData() throws -> [String:Any] {
        guard let settings = try PropertyListSerialization.propertyList(from:settings,format:nil) as? [String:Any],
              settings.keys.allSatisfy({ Self.preferences.contains($0) }) else { throw TransferError.integrity }
        let bounds: [String:ClosedRange<Double>] = [
            "lySize":18...44, "lySpacing":10...42, "lyOpacity":0.27...0.81, "lyOffset":-10...10,
            "lyRatio":0.49...0.66, "lyAlpha":0.59...1, "lyGlow":0...0.75, "lyWaveAmount":0...1.5,
            "lyLift":0...3, "lyZoom":0...0.05, "lySpeed":0.19...0.86, "lySoftness":0...0.8,
            "lyTint":0...8, "pcmLimit":0...4096
        ]
        for (key,value) in settings {
            if key == "smartLists" {
                guard let bytes = value as? Data else { throw TransferError.integrity }
                if !bytes.isEmpty { _ = try JSONDecoder().decode([SmartList].self,from:bytes) }
            } else if ["lyTarget","appearance.v1","lyTheme"].contains(key) {
                guard let s = value as? String, s.utf8.count <= 64 else { throw TransferError.integrity }
            } else {
                guard let n = value as? NSNumber, n.doubleValue.isFinite, (bounds[key] ?? (0...1)).contains(n.doubleValue) else { throw TransferError.integrity }
            }
        }
        return settings
    }

    static func linked(_ urls: [URL]) async throws -> [String:URL] {
        var result = [String:URL]()
        for url in urls {
            let sources = url.hasDirectoryPath ? try PackageFiles.directory(url) : [url]
            for source in sources where PackageFiles.audio.contains(source.pathExtension.lowercased()) {
                result[try PackageFiles.hash(source)] = source
            }
        }
        return result
    }

    static func stage(_ song: Song, source: URL, folder: URL, destination: URL, extras: Bool) async throws -> ImportedFile {
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:false)
        try Data().write(to:destination.appendingPathComponent(".resonance"))
        let file = destination.appendingPathComponent(song.file)
        try FileManager.default.copyItem(at:source,to:file)
        guard try PackageFiles.hash(file) == song.hash else { throw TransferError.integrity }
        let tags = try await AudioTags.read(file,fallback:song.stem)
        if extras && FileManager.default.fileExists(atPath:folder.path) {
            for url in try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) where extra(url.lastPathComponent) {
                try Task.checkCancellation()
                guard (try url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) != true else { throw TransferError.path }
                let output = destination.appendingPathComponent(url.lastPathComponent)
                let maxSize = url.pathExtension == "json" ? 8388608 : 20971520
                guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= maxSize else { throw TransferError.size }
                if url.lastPathComponent == "lyrics.json" {
                    let book = try JSONDecoder().decode(LyricsBook.self,from:Data(contentsOf:url))
                    guard book.schema == 1, book.versions.count <= 32 else { throw TransferError.integrity }
                } else if url.pathExtension == "json" {
                    let record = try JSONDecoder().decode(TranslationRecord.self,from:Data(contentsOf:url))
                    guard record.key.song == song.id else { throw TransferError.integrity }
                }
                try Data(contentsOf:url).write(to:output,options:.atomic)
            }
        }
        return ImportedFile(id:song.id,audio:file,digest:song.hash,bytes:Int64(try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0),tags:tags)
    }
}

@MainActor extension LibraryRepository {
    func rebuild(_ archive: LibraryArchive, unpacked: URL, merge: Bool, links: [URL], destination: URL,
                 progress: (Double) -> Void) async throws -> LibraryRepository {
        let access = links.filter { $0.startAccessingSecurityScopedResource() }
        defer { access.forEach { $0.stopAccessingSecurityScopedResource() } }
        try archive.validate()
        let local = try LibraryArchive(self,full:true)
        let localIDs = Set(local.songs.map(\.id))
        var lookup = try await LibraryArchive.linked(links)
        for song in tracks { lookup[song.contentDigest] = original(song) }
        let combined = merge ? local.songs + archive.songs.filter { !localIDs.contains($0.id) } : archive.songs
        let new = try LibraryRepository(directory:destination)
        var map = [UUID:Track](), hashes = Set<String>()
        var artists = [String:Artist]()
        var albums = [[String]:Album]()
        for (i,song) in combined.enumerated() {
            try Task.checkCancellation()
            let existing = merge && localIDs.contains(song.id)
            let dir = existing ? files.folder(song.id) : unpacked.appendingPathComponent("Media/"+song.id.uuidString)
            let source = existing || archive.full ? dir.appendingPathComponent(song.file) : lookup[song.hash]
            guard let source else { throw MusicError.missing }
            let file = try await LibraryArchive.stage(song,source:source,folder:dir,destination:new.files.folder(song.id),extras:true)
            let artistName = song.tags.artist.isEmpty ? "未知歌手" : song.tags.artist
            let albumName = song.tags.album.isEmpty ? "未知专辑" : song.tags.album
            let artist = artists[artistName] ?? Artist(artistName)
            artists[artistName] = artist
            let album = albums[[artistName,albumName]] ?? Album(albumName,artist:artist)
            albums[[artistName,albumName]] = album
            let track = Track(file,artist:artist,album:album)
            track.title = song.tags.title
            track.year = Int(song.tags.year)
            track.added = song.added
            track.lyrics = song.embedded
            track.hasArt = FileManager.default.fileExists(atPath:new.files.folder(song.id).appendingPathComponent("cover.jpg").path)
            if !hashes.insert(song.hash).inserted { track.digest += ":" + song.id.uuidString }
            new.context.insert(track)
            let profile = TagProfile(track,stem:song.stem)
            profile.update(file.tags)
            if let raw = song.raw { profile.raw = raw; profile.edits = song.edits }
            profile.taggedArtist = song.taggedArtist
            profile.taggedTitle = song.taggedTitle
            if let name = song.custom, FileManager.default.fileExists(atPath:new.files.folder(song.id).appendingPathComponent(name).path) {
                profile.cover = name
            }
            new.context.insert(profile)
            for date in song.history {
                let history = PlaybackHistory(track)
                history.date = date
                new.context.insert(history)
            }
            map[song.id] = track
            if song.favorite { try new.favorite(track) }
            progress(Double(i+1)/Double(combined.count+1))
        }
        let listIDs = Set(local.playlists.map(\.id))
        let all = merge ? local.playlists + archive.playlists.filter { !listIDs.contains($0.id) } : archive.playlists
        for info in all {
            try Task.checkCancellation()
            let list = Playlist(info.name)
            list.id = info.id
            new.context.insert(list)
            for (position,id) in info.tracks.enumerated() {
                guard let track = map[id] else { throw TransferError.integrity }
                new.context.insert(LibraryV1.PlaylistEntry(track,in:list,at:position))
            }
            let name = list.id.uuidString+".jpg"
            let cover = merge && listIDs.contains(info.id) ? files.root.deletingLastPathComponent().appendingPathComponent(name) :
                unpacked.appendingPathComponent("Lists/"+name)
            if FileManager.default.fileExists(atPath:cover.path) { try FileManager.default.copyItem(at:cover,to:new.coverURL(list)) }
        }
        try new.save()
        try Task.checkCancellation()
        let result = try LibraryRepository(directory:destination)
        guard result.tracks.count == combined.count, result.playlists.count == all.count else { throw TransferError.integrity }
        progress(1)
        return result
    }
}
