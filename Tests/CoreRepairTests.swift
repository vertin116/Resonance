import XCTest
@testable import Resonance

final class CoreRepairTests:XCTestCase {
    func testChineseDisplayTimingAndKana() {
        let words = [LyricsWord(text:"風",start:2,end:3),LyricsWord(text:"聲",start:3,end:4)]
        let doc = LyricsDocument(lines:[LyricsLine(text:"風聲",start:2,end:4,words:words,translation:"聽見風聲",singer:"B")],offset:0.12)
        let result = ChineseDisplay.simplified.project(doc)
        XCTAssertEqual(result.lines[0].text,"风声")
        XCTAssertEqual(result.offset,doc.offset)
        XCTAssertEqual(result.lines[0].translation,"听见风声")
        XCTAssertEqual(result.lines[0].words.map(\.start),[2,3])
        XCTAssertEqual(result.lines[0].words.map(\.text),["风","声"])
        XCTAssertEqual(result.lines[0].singer,"B")
        XCTAssertEqual(doc.lines[0].text,"風聲")
        XCTAssertEqual(ChineseDisplay.traditional.text("风声"),"風聲")
        XCTAssertEqual(ChineseDisplay.original.text("風聲"),"風聲")
        let japanese = LyricsDocument(lines:[LyricsLine(text:"風の音",translation:"風聲"),LyricsLine(text:"時間")])
        XCTAssertEqual(ChineseDisplay.simplified.project(japanese).lines[1].text,"時間")
        XCTAssertEqual(ChineseDisplay.simplified.project(japanese).lines[0].translation,"风声")
        let mismatch = LyricsDocument(lines:[LyricsLine(text:"風",words:words)])
        XCTAssertEqual(ChineseDisplay.simplified.project(mismatch).lines[0].text,"風")
        print("SCRIPT_ICU simplified and traditional fixtures",result.lines[0].text)
    }

    @MainActor func testAutoApplyGuard() {
        let query = SongFields(AudioTags(title:"Field",artist:"Iris",album:"Sky",duration:90))
        var hit = MetadataCandidate(fields:query,source:"test",lyrics:"[00:00]North\n[00:18]West\n[00:36]East\n[01:08]South",duration:90,score:96)
        XCTAssertTrue(BatchSearch.confident([hit],query:query,duration:90))
        XCTAssertFalse(BatchSearch.confident([hit,hit],query:query,duration:90))
        XCTAssertFalse(BatchSearch.confident([hit],query:query,duration:102))
        var other = query
        other.title = "Field (Live)"
        XCTAssertFalse(BatchSearch.confident([hit],query:other,duration:90))
        hit.score = 30
        XCTAssertFalse(BatchSearch.confident([hit],query:query,duration:90))
    }

    @MainActor func testQueueIdentityRaceAndClear() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let wav = dir.appendingPathComponent("Loop.wav")
        try TestTone.write(wav,seconds:30)
        let track = try await db.add(wav)
        let player = PlaybackCoordinator(db)
        player.play([track,track,track,track],at:0)
        player.change(.shuffle)
        let next = player.queue.upcoming
        player.reorder(next,from:[2],to:0)
        XCTAssertEqual(player.queue.upcoming.first,next[2])
        player.step()
        let snapshot = player.queue
        player.reorder(next,from:[0],to:2)
        XCTAssertEqual(player.queue.order,snapshot.order)
        player.removeEntries([next[2].id])
        XCTAssertEqual(player.queue.current,snapshot.current)
        player.removeEntries(Set(player.queue.upcoming.map(\.id)))
        XCTAssertTrue(player.queue.upcoming.isEmpty)
        XCTAssertEqual(player.queue.current,snapshot.current)
        XCTAssertEqual(try db.restore().0.order,player.queue.order)
        XCTAssertTrue(FileManager.default.fileExists(atPath:db.original(track).path))
        player.stopForUser()
    }

    @MainActor func testPlaybackWhileImporting() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let source = dir.appendingPathComponent("Play.wav")
        try TestTone.write(source,seconds:45)
        let song = try await db.add(source)
        var inputs = [URL]()
        for i in 0..<32 {
            let url = dir.appendingPathComponent("Clip\(i).wav")
            try TestTone.write(url,seconds:1,frequency:Double(500+i))
            inputs.append(url)
        }
        let player = PlaybackCoordinator(db)
        player.play([song],at:0)
        defer { player.stopForUser() }
        for _ in 0..<200 where player.engine.mediaTime < 0.1 { try await Task.sleep(for:.milliseconds(50)) }
        let start = player.engine.mediaTime
        let model = ImportModel()
        let result = await model.run(inputs,into:db)
        XCTAssertEqual(result.songs,32)
        XCTAssertEqual(player.current?.id,song.id)
        XCTAssertGreaterThan(player.engine.mediaTime,start)
        print("PLAY_IMPORT media",start,player.engine.mediaTime)
    }
}
