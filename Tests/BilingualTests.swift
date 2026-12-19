import XCTest
@testable import Resonance

final class BilingualTests: XCTestCase {
    private func sample(_ target: String = "zh-Hans") throws -> BilingualPage {
        let version = LyricVersion(name:"Test",source:.local,raw:"""
        [00:01]<00:01>Light <00:02>returns<00:03>
        [00:01]天亮了
        [00:05]We turn the little boat around
        [00:10]The sails are full again
        """)
        return try BilingualPage(key:TranslationKey(song:UUID(),version:version,target:target),
                                 original:version.document(),origin:.local)
    }

    func testStableAlignmentAndPreservedRoles() throws {
        var page = try sample()
        let item = TranslationBatch(key:page.key,source:"en",rows:[1,2],document:page.original,prepare:false)
        let result = try item.aligned([("2","船帆又鼓起来"),("1","我们调转船头")])
        XCTAssertThrowsError(try item.aligned([("1","a"),("1","b")]))
        XCTAssertThrowsError(try item.aligned([("9","a")]))
        XCTAssertThrowsError(try item.aligned([("1"," ")]))
        page.machine = TranslationRecord(key:page.key,source:"en",origin:.demonstration,lines:result)
        let doc = page.display(.preferred,preferHuman:true)
        XCTAssertEqual(doc.lines[1].translation,"我们调转船头")
        XCTAssertEqual(doc.lines.map(\.text),page.original.lines.map(\.text))
        XCTAssertEqual(doc.lines.map(\.start),page.original.lines.map(\.start))
        XCTAssertEqual(doc.lines.map(\.end),page.original.lines.map(\.end))
        XCTAssertEqual(doc.lines.map(\.words),page.original.lines.map(\.words))
        XCTAssertFalse(doc.lines[0].words.isEmpty)
        XCTAssertEqual(LyricsSynchronizer.line(doc,at:6),1)
        var duet = page.original
        duet.lines[1].singer = "B"
        duet.lines[1].harmony = "Turn"
        let mixed = BilingualPage(key:page.key,original:duet,origin:.local,machine:page.machine)
            .display(.preferred,preferHuman:true)
        XCTAssertEqual(mixed.lines[1].singer,"B")
        XCTAssertEqual(mixed.lines[1].harmony,"Turn")
        XCTAssertTrue(mixed.lines[1].pronunciation.isEmpty)
    }

    func testNaturalLanguageAndMixedLyrics() throws {
        XCTAssertEqual(LyricLanguages.detect("清晨的海风穿过安静的小镇，太阳从东方升起，照亮了我们的旅程。"),"zh-Hans")
        let page = try sample()
        var doc = page.original
        doc.lines[1].text = "The little boat is sailing through the quiet harbor under a clear blue sky."
        doc.lines[2].text = "青い海を眺めながら、私たちはいつもの帰り道をゆっくり歩きました。"
        let mixed = BilingualPage(key:page.key,original:doc,origin:.local)
        let groups = try LyricLanguages.groups(mixed,override:"",replace:false)
        XCTAssertEqual(Set(groups.map(\.language)),Set(["en","ja"]))
        XCTAssertThrowsError(try LyricLanguages.groups(page,override:"zh-Hans",replace:false))
        XCTAssertEqual(try LyricLanguages.groups(page,override:"en",replace:false).first?.rows,[1,2])
    }

    func testManualPrecedenceAndImport() throws {
        var page = try sample()
        page.edits[1] = "我的译文"
        page.machine = TranslationRecord(key:page.key,source:"en",origin:.demonstration,lines:[0:"旧",1:"自动"])
        XCTAssertEqual(page.display(.preferred,preferHuman:true).lines[0].translation,"天亮了")
        XCTAssertEqual(page.display(.preferred,preferHuman:false).lines[1].translation,"我的译文")
        XCTAssertEqual(page.display(.machine,preferHuman:true).lines[1].translation,"自动")
        XCTAssertEqual(try LyricLanguages.groups(page,override:"en",replace:true).first?.rows,[0,2])
        XCTAssertThrowsError(try page.importLines(LyricsParser.parse("少一行")))
        XCTAssertThrowsError(try page.importLines(LyricsParser.parse("[00:02]甲\n[00:05]乙\n[00:10]丙")))
        XCTAssertEqual(try page.importLines(LyricsParser.parse("甲\n乙\n丙"))[2],"丙")
    }

    @MainActor func testStorageOfflineRescanAndCacheClear() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir)
        let wave = dir.appendingPathComponent("Harbor.wav")
        try TestTone.write(wave)
        let track = try await db.add(wave)
        var version = LyricVersion(name:"Local",source:.local,raw:"[00:00]Hello\n[00:02]Harbor")
        try db.lyrics.add(version,to:track)
        let key = TranslationKey(song:track.id,version:version,target:"zh-Hans")
        let store = db.lyrics.translations
        try await store.save(TranslationRecord(key:key,source:"en",origin:.demonstration,lines:[0:"你好"]))
        try await store.save(TranslationRecord(key:key,source:"en",origin:.manual,lines:[1:"港湾"]))
        try await db.rescan(track)
        let reopened = try LibraryRepository(directory:dir)
        let song = try XCTUnwrap(reopened.tracks.first)
        let model = LyricTranslation()
        await model.load(try reopened.lyrics.book(song).active,song:song.id,target:"zh-Hans",
                         store:reopened.lyrics.translations,human:true,automatic:false)
        XCTAssertEqual(model.display?.lines.map(\.translation),["你好","港湾"])
        // A broken machine cache must not hide the original or earlier manual edits,
        // and must not start an automatic overwrite during the failed load.
        let machineURL = reopened.files.folder(song.id).appendingPathComponent("machine-" + key.file)
        try Data("invalid".utf8).write(to:machineURL,options:.atomic)
        await model.load(version,song:song.id,target:"zh-Hans",store:reopened.lyrics.translations,
                         human:true,automatic:true)
        XCTAssertEqual(model.display?.lines.map(\.text),["Hello","Harbor"])
        XCTAssertEqual(model.display?.lines.map(\.translation),["","港湾"])
        XCTAssertNotNil(model.message)
        XCTAssertFalse(model.busy)
        XCTAssertNotEqual(TranslationKey(song:song.id,version:version,target:"fr"),key)
        version.raw += "!"
        XCTAssertNotEqual(TranslationKey(song:song.id,version:version,target:"zh-Hans"),key)
        try await store.clearMachine([song.id])
        let manual = try await store.read(key,manual:true)
        let machine = try await store.read(key,manual:false)
        XCTAssertEqual(manual?.lines[1],"港湾")
        XCTAssertNil(machine)
    }

    @MainActor func testCancellationAndLateResponse() async throws {
        let page = try sample()
        let model = LyricTranslation()
        model.page = page
        let batch = TranslationBatch(key:page.key,source:"en",rows:[1],document:page.original,prepare:false)
        model.busy = true
        model.batch = batch
        XCTAssertTrue(model.accepts(batch))
        model.cancel()
        XCTAssertFalse(model.accepts(batch))
        model.page = try sample()
        model.busy = true
        model.batch = batch
        model.receive(batch,values:[1:"wrong song"])
        XCTAssertNil(model.page?.machine)
        model.cancel()
        let operation = Task {
            try await Task.sleep(for:.seconds(1))
            return try batch.aligned([("1","late")])
        }
        operation.cancel()
        do { _ = try await operation.value; XCTFail() } catch is CancellationError {}
    }

    @MainActor func testUnavailableAndFailurePreserveLyrics() throws {
        let model = LyricTranslation()
        model.page = try sample()
        model.refresh()
        for issue in [TranslationIssue.unsupported,.resources,.incomplete] {
            model.busy = true
            model.fail(issue)
            XCTAssertFalse(model.busy)
            XCTAssertEqual(model.issue,issue)
            XCTAssertEqual(model.message,issue.rawValue)
            XCTAssertEqual(model.display?.lines.first?.translation,"天亮了")
        }
    }
}
