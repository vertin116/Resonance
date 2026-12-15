import XCTest
import SwiftData
@testable import Resonance

final class CollectionTests: XCTestCase {
    func testEditableQueueKeepsCurrentIdentity() throws {
        let a = UUID(), b = UUID(), c = UUID()
        var q = MusicQueue([a,b,c], at: 1)
        let playing = q.current
        q.enqueue(a, next: true)
        q.enqueue(b, next: false)
        XCTAssertEqual(q.upcoming.map(\.track), [a,c,b])
        q.moveUpcoming([2], to: 0)
        XCTAssertEqual(q.upcoming.map(\.track), [b,a,c])
        q.removeUpcoming([1])
        XCTAssertEqual(q.upcoming.map(\.track), [b,c])
        XCTAssertEqual(q.current, playing)
        q.change(.shuffle)
        q.enqueue(c, next: true)
        XCTAssertEqual(q.upcoming.first?.track, c)
        q.removeUpcoming(IndexSet(integersIn: q.upcoming.indices))
        q.change(.ordered)
        XCTAssertEqual(q.current, playing)
        XCTAssertEqual(q.order.count, 1)
    }

    @MainActor
    func testPlaylistPersistenceAndDeletion() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try LibraryRepository(directory: dir)
        var songs: [Track] = []
        for n in 1...3 {
            let url = dir.appendingPathComponent("song\(n).wav")
            try TestTone.write(url, seconds: 2, frequency: 330 + Double(n) * 20)
            songs.append(try await db.add(url))
        }
        let list = try db.create("New")
        try db.append(songs, to: list)
        try db.append([songs[0]], to: list)
        XCTAssertEqual(list.entries.count, 3)
        try db.rename(list, "我的歌单")
        try db.reorder(Array(list.ordered.reversed()))
        try db.removeSongs([1], from: list)
        let reopened = try LibraryRepository(directory: dir)
        let copy = try XCTUnwrap(reopened.playlists.first)
        XCTAssertEqual(copy.name, "我的歌单")
        XCTAssertEqual(copy.songs.map(\.id), [songs[2].id, songs[0].id])
        let artURL = reopened.coverURL(copy)
        try Data([1]).write(to: artURL)
        try reopened.removeList(copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: artURL.path))
        XCTAssertTrue(try LibraryRepository(directory: dir).playlists.isEmpty)
        for song in songs {
            XCTAssertTrue(FileManager.default.fileExists(atPath: db.audio(song).path))
        }
    }

    func testOutOfSpaceRollsBackCopy() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var files = MusicFiles(root: dir.resolvingSymlinksInPath())
        try files.recover(live: [])
        let source = dir.appendingPathComponent("disk.wav")
        try TestTone.write(source)
        files.writeChunk = { output, data in
            try output.write(contentsOf: data.prefix(64))
            throw CocoaError(.fileWriteOutOfSpace)
        }
        do { _ = try await files.prepare(source) { _ in }; XCTFail("Expected out of space") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["disk.wav"])
    }

    @MainActor
    func testThousandRowIndexReopen() throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try LibraryRepository(directory: dir)
        let list = try db.create("Index")
        let context = try XCTUnwrap(list.modelContext)
        let artist = Artist("Fixture")
        context.insert(artist)
        let album = Album("Collection", artist: artist)
        context.insert(album)
        for i in 0..<1000 {
            let tags = AudioTags(title: "Index \(i)", duration: 120)
            let file = ImportedFile(id: UUID(), audio: dir.appendingPathComponent("audio.wav"),
                                    digest: "index-\(i)", bytes: 0, tags: tags)
            context.insert(Track(file, artist: artist, album: album))
        }
        try db.save()
        let begin = ContinuousClock.now
        let reopened = try LibraryRepository(directory: dir)
        XCTAssertEqual(reopened.tracks.count, 1000)
        print("Index reopen time:", begin.duration(to: .now))
    }
}
