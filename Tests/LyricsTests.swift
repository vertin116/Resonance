import XCTest
@testable import Resonance

final class LyricsTests: XCTestCase {
    @MainActor func testOggMediaClockAndPause() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try LibraryRepository(directory: dir)
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "OggFixtures", withExtension: "json"))
        let fixtures = try JSONDecoder().decode([String:Data].self, from: Data(contentsOf: source))
        let url = dir.appendingPathComponent("vorbis.ogg")
        try XCTUnwrap(fixtures["vorbis.ogg"]).write(to: url)
        let song = try await library.add(url)
        let doc = try LyricsParser.parse("[00:00]A\n[00:00.350]B")
        let engine = AudioPlaybackEngine()
        engine.load(library.audio(song), autoplay: false)
        engine.seek(0.4)
        for _ in 0..<100 where engine.seconds < 0.35 { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertEqual(LyricsSynchronizer.line(doc, at: engine.mediaTime),1)
        let paused = engine.mediaTime
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(engine.mediaTime,paused)
        engine.play()
        for _ in 0..<120 where engine.mediaTime < paused + 0.025 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThan(engine.mediaTime,paused)
        engine.pause(interrupted:true)
        let frozen = engine.mediaTime
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(engine.mediaTime,frozen)
        engine.clear()
        XCTAssertEqual(LyricsSynchronizer.line(doc, at: engine.mediaTime),0)
    }

    func testMultilingualOffsetsAndRepeat() throws {
        let doc = try LyricsParser.parse("[offset:+150]\n[00:01.250][00:05.25]月光\n[00:01.25]Moonlight\n[00:02.4]月明かり\n[00:03.3]달빛")
        XCTAssertEqual(doc.lines.count,4)
        XCTAssertEqual(doc.lines[0].translation,"Moonlight")
        XCTAssertEqual(doc.lines[3].text,"月光")
        XCTAssertTrue(doc.lines[0].words.isEmpty)
        XCTAssertNil(LyricsSynchronizer.line(doc, at: 1))
        XCTAssertEqual(LyricsSynchronizer.line(doc, at: 1.11),0)
        XCTAssertEqual(LyricsSynchronizer.line(doc, at: 6),3)
        XCTAssertEqual(LyricsSynchronizer.line(doc, at: 2.5),1)
        XCTAssertNil(LyricsSynchronizer.line(doc, at: 0))
        XCTAssertEqual(try LyricsParser.parse(doc.lrc).lines.count,4)
        let text = try LyricsParser.parse("Hello\n无时间")
        XCTAssertFalse(text.timed)
        XCTAssertNil(LyricsSynchronizer.line(text, at: 10))
    }

    func testWordIntervalsAndSilence() throws {
        let bare = try LyricsParser.parse("<00:04.000>晚<00:04.500>安<00:05.000>")
        XCTAssertEqual(bare.lines.first?.words.count,2)
        let doc = try LyricsParser.parse("[00:00.00]<00:00.00>共<00:00.40>鸣<00:00.950>\n[00:04.00]雨")
        let line = doc.lines[0]
        XCTAssertEqual(line.text,"共鸣")
        XCTAssertEqual(LyricsSynchronizer.word(line,at: 0.399),0)
        XCTAssertEqual(LyricsSynchronizer.word(line,at: 0.4),1)
        XCTAssertNil(LyricsSynchronizer.word(line,at: 0.95))
        XCTAssertNil(LyricsSynchronizer.line(doc,at: 2))
        XCTAssertEqual(LyricsSynchronizer.line(doc,at: 4),1)
    }

    func testTTML() throws {
        let text = """
        <tt xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>
        <p begin="00:00:01.000" end="3s" ttm:agent="v1"><span begin="1000ms" end="2s">南</span><span begin="2s" end="3s">风</span><span ttm:role="x-translation">Wind</span><span ttm:role="x-roman">nan feng</span><span ttm:role="x-bg">啊</span></p>
        <p begin="4s" end="5s" ttm:agent="v2">海</p></div></body></tt>
        """
        let doc = try LyricsParser.parse(text)
        XCTAssertEqual(doc.lines[0].words.count,2)
        XCTAssertEqual(doc.lines[0].translation,"Wind")
        XCTAssertEqual(doc.lines[0].pronunciation,"nan feng")
        XCTAssertEqual(doc.lines[0].harmony,"啊")
        XCTAssertEqual(doc.lines[1].singer,"v2")
        XCTAssertNil(LyricsSynchronizer.line(doc, at: 3.5))
    }

    func testEncodingsAndBounds() throws {
        XCTAssertEqual(try LyricsParser.decode(Data([0xd6,0xd0,0xce,0xc4])),"中文")
        XCTAssertEqual(try LyricsParser.decode(XCTUnwrap("雨".data(using: .utf16))),"雨")
        XCTAssertThrowsError(try LyricsParser.decode(Data([0,0,255])))
        XCTAssertThrowsError(try LyricsParser.parse("[02:89]bad"))
        XCTAssertThrowsError(try LyricsParser.parse("[999999:00]bad"))
        XCTAssertThrowsError(try LyricsParser.parse("<!DOCTYPE tt [<!ENTITY a SYSTEM 'file:///tmp/no'>]><tt>&a;</tt>"))
        XCTAssertThrowsError(try LyricsParser.parse("<tt><p>"))
        XCTAssertThrowsError(try LyricsParser.parse(String(repeating:"a",count:1048577)))
        let doc = try LyricsParser.parse((0..<5000).map { "[\($0/60):\($0%60)]行" }.joined(separator:"\n"))
        XCTAssertEqual(LyricsSynchronizer.line(doc, at: 4998.1),4998)
    }

    @MainActor func testSidecarVersionsPersistenceAndRemoval() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try LibraryRepository(directory: dir)
        let wave = dir.appendingPathComponent("Sea.wav")
        let url = dir.appendingPathComponent("Sea.lrc")
        try TestTone.write(wave)
        try "[00:00]海".write(to: url,atomically:true,encoding:.utf8)
        let imports = ImportModel()
        imports.start([url,wave], into: library)
        await imports.task?.value
        XCTAssertNil(imports.report)
        let song = try XCTUnwrap(library.tracks.first)
        let original = try XCTUnwrap(library.lyrics.book(song).active)
        XCTAssertEqual(original.source,.local)
        let edit = LyricVersion(name:"编辑",source:.edited,raw:"[00:01]海浪",adjustment:0.3)
        try library.lyrics.add(edit,to:song)
        try await library.rescan(song)
        let reopened = try LibraryRepository(directory:dir)
        let item = try XCTUnwrap(reopened.tracks.first)
        var book = try reopened.lyrics.book(item)
        XCTAssertEqual(book.active?.id,edit.id)
        XCTAssertEqual(try book.active?.document().offset,0.3)
        book.choice = original.id
        try reopened.lyrics.write(book,for:item)
        XCTAssertEqual(try reopened.lyrics.book(item).active?.raw,original.raw)
        try reopened.lyrics.remove(original.id,from:item)
        XCTAssertEqual(try reopened.lyrics.book(item).active?.id,edit.id)
        let folder = reopened.files.folder(item.id)
        try reopened.delete(item)
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:url.path))
    }

    @MainActor func testCatalogAndExplicitFields() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try LibraryRepository(directory:dir)
        let wave = dir.appendingPathComponent("星.wav")
        try TestTone.write(wave)
        let song = try await db.add(wave)
        var query = db.query(song)
        query.artist = "小雨"
        let service = Discovery { _,kind in
            if kind == .lyrics {
                return Data(#"[{"trackName":"星 DJ","artistName":"小雨","duration":180,"plainLyrics":"错版"},{"trackName":"星","artistName":"小雨","duration":6,"syncedLyrics":"[00:00]星"}]"#.utf8)
            }
            return Data(#"{"recordings":[{"title":"星","length":6000,"artist-credit":[{"name":"小雨"}],"releases":[{"title":"夜","date":"2024-05"}]}]}"#.utf8)
        }
        let hits = try await service.lyrics(for: query,duration:6)
        XCTAssertEqual(hits.count,2)
        XCTAssertGreaterThan(hits[0].score,hits[1].score)
        XCTAssertNil(try db.lyrics.book(song).active)
        try db.confirm(hits[0],for:song,keys:[],image:nil)
        let records = try await service.candidates(for:query,duration:6)
        let hit = try XCTUnwrap(records.first)
        var changed = db.values(song)
        changed.title = "保留我"
        try db.edit(song,fields:changed)
        try db.confirm(hit,for:song,keys:[1,5],image:nil)
        let reopened = try LibraryRepository(directory:dir)
        let copy = try XCTUnwrap(reopened.tracks.first)
        XCTAssertEqual(copy.performer,"小雨")
        XCTAssertEqual(copy.title,"保留我")
        XCTAssertEqual(copy.year,2024)
        XCTAssertEqual(try reopened.lyrics.book(copy).active?.raw,"[00:00]星")
    }

    @MainActor func testFailuresAndCancellation() async throws {
        let close = SongFields(AudioTags(title:"夢 · Wind",artist:"岸",duration:12))
        let candidate = MetadataCandidate(fields: SongFields(AudioTags(title:"梦 Wind",artist:"岸",duration:12)),
                                      source:"unit",duration:12)
        let exact = Discovery.rank(candidate,query:close,duration:12)
        XCTAssertGreaterThanOrEqual(exact,85)
        XCTAssertLessThan(Discovery.rank(candidate,query:close,duration:95),exact)
        do {
            _ = try await Discovery { _,_ in Data("{}".utf8) }.lyrics(for:close,duration:12)
            XCTFail("Expected a malformed response")
        } catch { XCTAssertTrue(error is SearchFailure) }
        XCTAssertThrowsError(try PublicCatalog.validate(429))
        XCTAssertThrowsError(try PublicCatalog.validate(503))
        let query = SongFields(AudioTags(title:"雨",duration:6))
        let empty = try await Discovery { _,_ in Data("[]".utf8) }.lyrics(for:query,duration:6)
        XCTAssertTrue(empty.isEmpty)
        do {
            _ = try await Discovery { _,_ in throw URLError(.timedOut) }.lyrics(for:query,duration:6)
            XCTFail("Timeout was swallowed")
        } catch { XCTAssertEqual((error as? URLError)?.code,.timedOut) }
        let task = Task {
            try await Discovery { _,_ in try await Task.sleep(for:.seconds(5)); return Data() }
                .lyrics(for:query,duration:6)
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled search returned") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
