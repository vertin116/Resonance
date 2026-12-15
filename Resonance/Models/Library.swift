import Foundation
import SwiftData

enum LibraryV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Track.self, Artist.self, Album.self, Playlist.self, PlaylistEntry.self,
         PlaybackHistory.self, PlaybackState.self]
    }

    @Model final class Track {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var digest: String
        var fileName: String
        var title: String
        var artist: Artist?
        var album: Album?
        var added: Date
        var duration: Double
        var bytes: Int64
        var codec: String?
        var sampleRate: Double?
        var bitDepth: Int?
        var bitRate: Int?
        var year: Int?
        var number: Int?
        var lyrics: String?
        var hasArt: Bool
        @Relationship(deleteRule: .cascade, inverse: \PlaybackHistory.track)
        var history: [PlaybackHistory] = []
        @Relationship(deleteRule: .cascade, inverse: \PlaylistEntry.track)
        var entries: [PlaylistEntry] = []

        init(_ file: ImportedFile, artist: Artist, album: Album) {
            id = file.id
            digest = file.digest
            fileName = file.audio.lastPathComponent
            self.artist = artist
            self.album = album
            title = file.tags.title
            added = Date()
            duration = file.tags.duration
            bytes = file.bytes
            codec = file.tags.codec
            sampleRate = file.tags.rate
            bitDepth = file.tags.bits
            bitRate = file.tags.bitRate
            year = file.tags.year
            number = file.tags.number
            lyrics = file.tags.lyrics
            hasArt = file.tags.hasArt
        }

        var performer: String { artist?.name ?? "未知歌手" }
        var record: String { album?.name ?? "未知专辑" }
    }

    @Model final class Artist {
        @Attribute(.unique) var id: UUID
        var name: String
        @Relationship(inverse: \Track.artist) var tracks: [Track] = []
        init(_ name: String) { id = UUID(); self.name = name }
    }

    @Model final class Album {
        @Attribute(.unique) var id: UUID
        var name: String
        var artist: Artist?
        @Relationship(inverse: \Track.album) var tracks: [Track] = []
        init(_ name: String, artist: Artist) {
            id = UUID()
            self.name = name
            self.artist = artist
        }
    }

    @Model final class Playlist {
        @Attribute(.unique) var id: UUID
        var name: String
        @Relationship(deleteRule: .cascade, inverse: \PlaylistEntry.playlist)
        var entries: [PlaylistEntry] = []
        init(_ name: String) { id = UUID(); self.name = name }
    }

    @Model final class PlaylistEntry {
        @Attribute(.unique) var id: UUID
        var playlist: Playlist?
        var track: Track?
        var position: Int
        init(_ track: Track, in playlist: Playlist, at position: Int) {
            id = UUID()
            self.track = track
            self.playlist = playlist
            self.position = position
        }
    }

    @Model final class PlaybackHistory {
        @Attribute(.unique) var id: UUID
        var track: Track?
        var date: Date
        init(_ track: Track) { id = UUID(); self.track = track; date = Date() }
    }

    @Model final class PlaybackState {
        @Attribute(.unique) var key: String
        var queue: Data
        var seconds: Double
        init() { key = "local"; queue = Data(); seconds = 0 }
    }
}

typealias Track = LibraryV1.Track
typealias Artist = LibraryV1.Artist
typealias Album = LibraryV1.Album
typealias Playlist = LibraryV1.Playlist
typealias PlaybackHistory = LibraryV1.PlaybackHistory
typealias PlaybackState = LibraryV1.PlaybackState

enum LibraryV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(2, 0, 0) }
    static var models: [any PersistentModel.Type] { LibraryV1.models + [TagProfile.self] }
}

enum LibraryMigration: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [LibraryV1.self, LibraryV2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: LibraryV1.self, toVersion: LibraryV2.self)]
    }
}
