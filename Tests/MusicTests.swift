import XCTest
import Foundation
@testable import Resonance

final class MusicTests: XCTestCase {
    private func directory() throws -> URL {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir
    }

    @MainActor
    func testImportMetadataDuplicateAndDelete() async throws {
        let dir = try directory()
        let source = dir.appendingPathComponent("声波.wav")
        let other = dir.appendingPathComponent("renamed.wav")
        try TestTone.write(source)
        try FileManager.default.copyItem(at: source, to: other)
        let library = try LibraryRepository(directory: dir)
        let song = try await library.add(source)
        let copy = library.audio(song)
        XCTAssertEqual(song.title, "声波")
        XCTAssertEqual(song.performer, "未知歌手")
        XCTAssertEqual(song.duration, 6, accuracy: 0.02)
        XCTAssertEqual(song.sampleRate, 44100)
        XCTAssertEqual(song.bitDepth, 16)
        XCTAssertEqual(song.codec, "PCM")
        XCTAssertEqual(song.bytes, Int64(try Data(contentsOf: source).count))
        XCTAssertFalse(song.hasArt)
        XCTAssertNil(song.year)
        XCTAssertNotEqual(source, copy)
        do {
            try await library.add(other)
            XCTFail("Accepted duplicate")
        } catch MusicError.duplicate {}
        XCTAssertEqual(library.tracks.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.files.root.path).count, 1)
        try library.delete(song)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: other))
        XCTAssertTrue(try LibraryRepository(directory: dir).tracks.isEmpty)
    }

    @MainActor
    func testCorruptImportAndCancellationLeaveNoCopy() async throws {
        let dir = try directory()
        let file = dir.appendingPathComponent("broken.wav")
        try Data("invalid audio".utf8).write(to: file)
        let library = try LibraryRepository(directory: dir)
        do { try await library.add(file); XCTFail("Accepted broken WAV") }
        catch MusicError.invalid {}
        let valid = dir.appendingPathComponent("valid.wav")
        try TestTone.write(valid, seconds: 12)
        let task = Task { @MainActor in
            _ = try await library.add(valid) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do { _ = try await task.value; XCTFail("Ignored cancellation") }
        catch is CancellationError {}
        XCTAssertTrue(library.tracks.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: library.files.root.path).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: valid.path))
    }

    func testQueueModesAndDuplicateEntries() throws {
        let a = UUID(), b = UUID()
        var queue = MusicQueue([a,b,a])
        XCTAssertNotEqual(queue.order[0].id, queue.order[2].id)
        XCTAssertTrue(queue.advance())
        XCTAssertEqual(queue.current?.track, b)
        queue.change(.one)
        XCTAssertTrue(queue.advance(natural: true))
        XCTAssertEqual(queue.index, 1)
        XCTAssertTrue(queue.advance())
        XCTAssertEqual(queue.index, 2)
        queue.change(.all)
        XCTAssertTrue(queue.advance(natural: true))
        XCTAssertEqual(queue.index, 0)
        XCTAssertTrue(queue.advance(back: true))
        queue.change(.ordered)
        XCTAssertFalse(queue.advance(natural: true))
        let original = queue.order
        queue.change(.shuffle)
        XCTAssertEqual(queue.current, original.last)
        XCTAssertEqual(Set(queue.order.map(\.id)), Set(original.map(\.id)))
        let saved = try JSONDecoder().decode(MusicQueue.self, from: JSONEncoder().encode(queue))
        XCTAssertEqual(saved.order, queue.order)
        queue.change(.ordered)
        XCTAssertEqual(queue.order, original)
        queue.prune { $0 != a }
        XCTAssertEqual(queue.current?.track, b)
    }

    @MainActor
    private func eventually(_ predicate: () -> Bool) async throws {
        for _ in 0..<150 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Timed out waiting for AVPlayer")
    }

    @MainActor
    private func playAndClose(_ dir: URL) async throws -> UUID {
        let library = try LibraryRepository(directory: dir)
        let first = dir.appendingPathComponent("First.wav")
        let second = dir.appendingPathComponent("Second.wav")
        try TestTone.write(first, seconds: 12)
        try TestTone.write(second, seconds: 12, frequency: 660)
        let a = try await library.add(first)
        let b = try await library.add(second)
        try FileManager.default.removeItem(at: first)
        let player = PlaybackCoordinator(library)
        player.play([a,b], at: 0)
        try await eventually { player.engine.status == .playing && player.engine.seconds > 0.15 }
        player.toggle()
        XCTAssertEqual(player.engine.status, .paused)
        player.engine.seek(4)
        try await eventually { abs(player.engine.seconds - 4) < 0.15 }
        player.toggle()
        try await eventually { player.engine.seconds > 4.25 }
        player.step()
        XCTAssertEqual(player.current?.id, b.id)
        try await eventually { player.engine.status == .playing }
        player.step(back: true)
        try await eventually { player.engine.status == .playing }
        player.toggle()
        player.engine.seek(3)
        try await eventually { abs(player.engine.seconds - 3) < 0.15 }
        player.change(.all)
        player.save()
        return a.id
    }

    @MainActor
    func testAVPlayerAndDiskRestorePaused() async throws {
        let dir = try directory()
        let id = try await playAndClose(dir)
        let library = try LibraryRepository(directory: dir)
        let restored = PlaybackCoordinator(library)
        XCTAssertEqual(library.tracks.count, 2)
        XCTAssertEqual(library.recent.first?.id, id)
        XCTAssertEqual(restored.current?.id, id)
        XCTAssertEqual(restored.current?.title, "First")
        XCTAssertEqual(restored.queue.order.count, 2)
        XCTAssertEqual(restored.queue.mode, .all)
        try await eventually { abs(restored.engine.seconds - 3) < 0.15 }
        XCTAssertFalse(restored.engine.wantsPlayback)
        XCTAssertEqual(restored.engine.status, .paused)
        restored.delete(try XCTUnwrap(restored.current))
        XCTAssertEqual(restored.current?.title, "Second")
        XCTAssertEqual(restored.queue.order.count, 1)
    }

    @MainActor
    func testNaturalEndAdvancesAndStops() async throws {
        let dir = try directory()
        let library = try LibraryRepository(directory: dir)
        let file = dir.appendingPathComponent("Short.wav")
        try TestTone.write(file, seconds: 1)
        let song = try await library.add(file)
        let player = PlaybackCoordinator(library)
        player.play([song, song], at: 0)
        try await eventually { player.queue.index == 1 }
        try await eventually { !player.engine.wantsPlayback && player.engine.status == .paused }
        XCTAssertEqual(player.queue.index, 1)
    }
}
