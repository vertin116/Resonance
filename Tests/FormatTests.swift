import XCTest
import UIKit
@testable import Resonance

final class FormatTests: XCTestCase {
    @MainActor
    func testGeneratedBatchAndTags() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try LibraryRepository(directory: dir)
        let url = try XCTUnwrap(Bundle(for: FormatTests.self).url(forResource: "AudioFixtures", withExtension: "json"))
        let fixtures = try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: url))
        var urls: [URL] = []
        for (name, data) in fixtures.sorted(by: { $0.key < $1.key }) {
            let file = dir.appendingPathComponent(name)
            try data.write(to: file)
            urls.append(file)
        }
        let model = ImportModel()
        model.start(urls, into: library)
        await model.task?.value
        XCTAssertNil(model.report, model.report ?? "")
        XCTAssertEqual(model.fraction, 1)
        XCTAssertEqual(library.tracks.count, 6)
        for track in library.tracks {
            print("Decoded", track.title, track.codec ?? "unknown", track.duration)
            XCTAssertGreaterThan(track.duration, 0.2)
        }
        let song = try XCTUnwrap(library.tracks.first { $0.title == "海边日出" })
        XCTAssertEqual(song.performer, "共鸣工作室")
        XCTAssertEqual(song.record, "潮汐")
        XCTAssertEqual(song.lyrics, "远山浮出海面")
        XCTAssertTrue(song.hasArt)
        XCTAssertNotNil(UIImage(contentsOfFile: library.files.folder(song.id).appendingPathComponent("cover.jpg").path))
    }

    @MainActor
    func testOrphanRecoveryProtectsUnmarkedFiles() throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = MusicFiles(root: dir.resolvingSymlinksInPath())
        let orphan = files.folder(UUID())
        let other = files.folder(UUID())
        for url in [orphan, other] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try Data().write(to: orphan.appendingPathComponent(".resonance"))
        try files.recover(live: [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }
}
