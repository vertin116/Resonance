import XCTest
@testable import Resonance

final class ImportSessionTests: XCTestCase {
    @MainActor func testMixedFilesAndRecovery() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let wav = dir.appendingPathComponent("First.wav")
        let second = dir.appendingPathComponent("Second.mgg")
        let locked = dir.appendingPathComponent("Protected.mflac")
        let missing = dir.appendingPathComponent("Gone.mp3")
        try TestTone.write(wav,seconds:1)
        try FileManager.default.copyItem(at:wav,to:second)
        try Data("unknown".utf8).write(to:locked)
        let model = ImportModel()
        let result = await model.run([wav,second,locked,missing],into:db)
        XCTAssertEqual(result.songs,1)
        XCTAssertEqual(result.duplicates,1)
        XCTAssertEqual(result.errors.count,2)
        XCTAssertEqual(model.journal.phase,.partial)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:db.files.root.path).count,1)
        let fresh = ImportModel()
        fresh.restore(db)
        XCTAssertTrue(fresh.hasFailures)
        fresh.resume(db)
        await fresh.task?.value
        XCTAssertEqual(db.tracks.count,1)
        XCTAssertTrue(FileManager.default.fileExists(atPath:locked.path))
    }

    @MainActor func testPauseRestartAndCancel() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let url = dir.appendingPathComponent("Sample.wav")
        try TestTone.write(url,seconds:1)
        let model = ImportModel()
        model.start([url],into:db)
        while !model.running && model.task != nil { await Task.yield() }
        model.pause()
        await model.task?.value
        let fresh = ImportModel()
        fresh.restore(db)
        XCTAssertTrue(fresh.canResume)
        fresh.resume(db)
        await fresh.task?.value
        XCTAssertEqual(db.tracks.count,1)
        var crash = fresh.journal
        crash.phase = .working
        crash.policy = .keep
        crash.sources = await ImportJournal.capture([url])
        crash.planned = crash.completed
        crash.completed = [:]
        crash.summary = ImportSummary()
        try crash.save(db.files)
        fresh.restore(db)
        fresh.resume(db)
        await fresh.task?.value
        XCTAssertEqual(db.tracks.count,1)
        fresh.start([url],into:db)
        while !fresh.running && fresh.task != nil { await Task.yield() }
        fresh.cancel(db)
        await fresh.task?.value
        XCTAssertEqual(fresh.journal.phase,.cancelled)
    }

    @MainActor func testCommitFailureRemovesStagedFiles() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let url = dir.appendingPathComponent("Plain.mgg")
        let wav = dir.appendingPathComponent("Plain.wav")
        try TestTone.write(wav,seconds:1)
        try FileManager.default.copyItem(at:wav,to:url)
        db.failNextImport = true
        let model = ImportModel()
        let result = await model.run([url],into:db)
        XCTAssertEqual(result.errors.count,1)
        XCTAssertTrue(db.tracks.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:db.files.root.path).isEmpty)
        model.resume(db)
        await model.task?.value
        XCTAssertEqual(db.tracks.first?.fileName,"audio.wav")
    }
}
