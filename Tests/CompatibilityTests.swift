import XCTest
import AVFoundation
import MediaPlayer
import SwiftData
@testable import Resonance

final class CompatibilityTests: XCTestCase {
    func testID3Revisions() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
        defer { try? FileManager.default.removeItem(at: url) }
        var tail = Data("TAGClassic".utf8)
        tail.append(Data(repeating: 0, count: 128 - tail.count))
        try tail.write(to: url)
        XCTAssertEqual(try ContainerTags.read(url)["TITLE"], "Classic")
        for version: UInt8 in [3,4] {
            var body = Data([version == 3 ? 1 : 3])
            body.append(try XCTUnwrap("日出".data(using: version == 3 ? .utf16 : .utf8)))
            var frame = Data("TIT2".utf8)
            frame.append(contentsOf: [0,0,0,UInt8(body.count),0,0])
            frame.append(body)
            var file = Data("ID3".utf8)
            file.append(contentsOf: [version,0,0,0,0,0,UInt8(frame.count)])
            file.append(frame)
            file.append(tail)
            try file.write(to: url)
            XCTAssertEqual(try ContainerTags.read(url)["TITLE"], "日出")
        }
    }

    func testFilenameHints() {
        for suffix in ["_H"," HQ"," SQ","_Hi-Res","_320kbps","_FLAC","_Lossless"] {
            let hints = FilenameHints.options("山 - 风" + suffix)
            XCTAssertEqual(hints.first?.0, "风")
            XCTAssertEqual(hints.last?.0, "山")
        }
        XCTAssertEqual(FilenameHints.options("01 - 夜").first?.0, "夜")
        XCTAssertEqual(FilenameHints.options("甲_乙").first?.1, "甲")
        XCTAssertTrue(FilenameHints.options("Lossless").isEmpty)
    }

    @MainActor
    func testUpgradeAndRescan() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = MusicFiles(root: dir.appendingPathComponent("Media"))
        try files.recover(live: [])
        let url = dir.appendingPathComponent("old.wav")
        try TestTone.write(url)
        let blob = try await files.prepare(url, progress: { _ in })
        try autoreleasepool {
            let schema = Schema(versionedSchema: LibraryV1.self)
            let config = ModelConfiguration(schema: schema, url: dir.appendingPathComponent("Music.store"),
                                            cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(container)
            let artist = Artist("未知歌手")
            let song = Track(blob, artist: artist, album: Album("旧", artist: artist))
            song.lyrics = "保留"
            context.insert(song)
            try context.save()
        }
        let db = try LibraryRepository(directory: dir)
        let track = try XCTUnwrap(db.tracks.first)
        XCTAssertEqual(track.id, blob.id)
        try db.favorite(track)
        try db.record(track)
        try db.append([track], to: db.create("测试"))
        var fields = db.values(track)
        fields.title = "用户"
        fields.genre = "测试"
        fields.artist = "编辑"
        try db.edit(track, fields: fields)
        try await db.rescan(track)
        let reopened = try LibraryRepository(directory: dir)
        let result = try XCTUnwrap(reopened.tracks.first)
        XCTAssertEqual(result.title, "用户")
        XCTAssertEqual(result.performer, "编辑")
        XCTAssertEqual(reopened.values(result).genre, "测试")
        XCTAssertEqual(result.lyrics, "保留")
        XCTAssertEqual(reopened.playlists.first?.songs.first?.id, blob.id)
        XCTAssertTrue(reopened.liked.contains(blob.id))
        XCTAssertEqual(reopened.recent.first?.id, blob.id)
        XCTAssertEqual(try Data(contentsOf: reopened.original(result)), try Data(contentsOf: url))
        try reopened.edit(result, fields: reopened.values(result, original: true), restore: true)
        XCTAssertEqual(result.title, "old")
    }

    @MainActor
    func testArtworkSwitchAndPause() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try LibraryRepository(directory: dir)
        let url = dir.appendingPathComponent("a.wav")
        try TestTone.write(url, seconds: 6)
        let a = try await db.add(url)
        let second = dir.appendingPathComponent("b.wav")
        try TestTone.write(second, seconds: 5)
        let b = try await db.add(second)
        let image = db.artwork.fallback(db.artKey(a))
        XCTAssertGreaterThan(image.size.width, 0)
        try db.edit(a, fields: db.values(a), jpeg: XCTUnwrap(image.jpegData(compressionQuality: 0.8)))
        let player = PlaybackCoordinator(db)
        player.installSystemControls()
        player.play([a,b], at: 0)
        let system = try XCTUnwrap(player.controls)
        XCTAssertEqual(system.artworkID?.id, a.id)
        player.step()
        player.stopForUser()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(system.artworkID, db.artKey(b))
        let values = try XCTUnwrap(system.lastFields)
        XCTAssertEqual(values[MPMediaItemPropertyTitle] as? String, b.title)
        XCTAssertNotNil(values[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, player.engine.seconds)
    }
    func testLimits() {
        var tags = ContainerTags()
        XCTAssertThrowsError(try tags.comments(Data([255,255,255,255])))
        XCTAssertThrowsError(try tags.comments(Data([0,0,0,0,1,0,0,0,255,255,255,255])))
        XCTAssertThrowsError(try tags.readPicture(Data(repeating: 255, count: 12)))
        XCTAssertNil(tags["TITLE"])
    }

    func testRotation() {
        var disc = VinylRotationController()
        var time = ContinuousClock.now
        var expected = 0.0
        for i in 0..<100 {
            disc.setPlaying(true, at: time)
            XCTAssertEqual(disc.angle(at: time), expected, accuracy: 1e-6)
            let step = i == 0 ? 21.0 : 0.01
            time = time.advanced(by: .seconds(step))
            expected += 18 * step
            disc.setPlaying(true, at: time)
            disc.setPlaying(false, at: time)
            time = time.advanced(by: .seconds(120))
            XCTAssertEqual(disc.angle(at: time), expected, accuracy: 1e-6)
        }
        XCTAssertEqual(VinylRotationController().angle(at: time), 0)
    }

    @MainActor
    func testPlaybackMatrix() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try LibraryRepository(directory: dir)
        var samples = [String: Data]()
        for name in ["OggFixtures","AudioFixtures"] {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
            samples.merge(try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: url))) { a, _ in a }
        }
        XCTAssertEqual(samples.count, 8)
        let wav = dir.appendingPathComponent("tone.wav")
        try TestTone.write(wav, seconds: 1)
        try TestTone.tag(wav, title: "节拍", artist: "节奏", album: "工作室")
        samples["tone.wav"] = try Data(contentsOf: wav)
        for (name, bytes) in samples.sorted(by: { $0.key < $1.key }) {
            let url = dir.appendingPathComponent(name)
            try bytes.write(to: url)
            let song = try await db.add(url)
            if name == "tone.wav" {
                XCTAssertEqual(song.performer, "节奏")
                XCTAssertEqual(song.title, "节拍")
                XCTAssertEqual(song.record, "工作室")
            }
            if name.hasSuffix(".ogg") {
                XCTAssertEqual(song.title, "微光")
                XCTAssertEqual(song.performer, "岸 / River")
                XCTAssertEqual(song.record, "月出")
                XCTAssertEqual(song.lyrics, "风吹过")
                XCTAssertEqual(song.hasArt, name == "vorbis.ogg")
                XCTAssertEqual(db.values(song).albumArtist, "合奏")
                XCTAssertEqual(db.values(song).genre, "Tone")
                XCTAssertEqual(song.year, 2025)
                XCTAssertEqual(song.number, 3)
                XCTAssertEqual(db.profiles[song.id]?.channels, 2)
                XCTAssertEqual(song.duration, 1, accuracy: 0.002)
                let pcm = dir.appendingPathComponent(name + ".caf")
                let opus = name == "opus.ogg"
                try OggPlayback.render(url, to: pcm, opus: opus, rate: opus ? 48000 : 44100,
                                       channels: 2, duration: 1)
                XCTAssertEqual(try AVAudioFile(forReading: pcm).length, opus ? 48000 : 44100)
                let truncated = dir.appendingPathComponent("bad.ogg")
                try bytes.dropLast(8).write(to: truncated)
                XCTAssertThrowsError(try ContainerTags.read(truncated))
            }
            let item = AVPlayerItem(asset: AudioTags.asset(db.audio(song)))
            let player = AVPlayer(playerItem: item)
            for _ in 0..<200 where item.status == .unknown {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(item.status, .readyToPlay, name)
            let target = song.duration * 0.25
            let moved = await player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                          toleranceBefore: .zero, toleranceAfter: .zero)
            XCTAssertTrue(moved, name)
            XCTAssertEqual(player.currentTime().seconds, target, accuracy: 0.08, name)
            player.play()
            for _ in 0..<200 where player.currentTime().seconds < target + 0.05 {
                try await Task.sleep(for: .milliseconds(25))
            }
            player.pause()
            XCTAssertGreaterThan(player.currentTime().seconds, target + 0.04, name)
            XCTAssertEqual(item.duration.seconds, song.duration, accuracy: 0.13, name)
            print("Matrix", name, song.duration, item.duration.seconds, player.currentTime().seconds)
        }
    }
}
