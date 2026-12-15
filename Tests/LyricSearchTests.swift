import XCTest
@testable import Resonance

private actor Requests {
    var urls = [URL]()
    func append(_ url: URL) -> Int {
        urls.append(url)
        return urls.count
    }
}

final class LyricSearchTests: XCTestCase {
    private var radio: SongFields {
        SongFields(AudioTags(title:"郁可唯 (时间煮雨)",artist:"示例上传者",album:"示例节目",duration:254.14))
    }

    @MainActor func testFallbackAndChineseEncoding() async throws {
        let requests = Requests()
        let service = Discovery { url,_ in
            let n = await requests.append(url)
            if n < 4 { return Data("[]".utf8) }
            return Data(#"[{"trackName":"时间煮雨","artistName":"郁可唯","duration":247,"syncedLyrics":"[00:01]雨"}]"#.utf8)
        }
        let result = try await service.lyrics(for:radio,duration:254.14)
        let urls = await requests.urls
        XCTAssertEqual(urls.count,4)
        XCTAssertEqual(Set(urls).count,4)
        let last = try XCTUnwrap(urls.last)
        XCTAssertEqual(last.host,"lrclib.net")
        XCTAssertEqual(last.path,"/api/search")
        XCTAssertTrue(last.absoluteString.contains("track_name=%E6%97%B6%E9%97%B4%E7%85%AE%E9%9B%A8"))
        XCTAssertFalse(last.absoluteString.contains("album_name"))
        XCTAssertEqual(URLComponents(url:last,resolvingAgainstBaseURL:false)?.queryItems?.first?.value,"郁可唯")
        XCTAssertEqual(result.first?.lyricType,"逐行")
        XCTAssertEqual(radio.artist,"示例上传者")
        let encoded = try service.url("https://lrclib.net/api/search",["q":"雨 + 梦 & 星"])
        XCTAssertTrue(encoded.absoluteString.contains("%20%2B%20"))
        XCTAssertTrue(encoded.absoluteString.contains("%26"))
    }

    @MainActor func testCleaningAndSingers() {
        var fields = radio
        fields.title = "０１． 郁可唯（時間煮雨） [SQ]"
        let simple = LyricQuery(fields).clean
        XCTAssertEqual(simple.title,"时间煮雨")
        XCTAssertEqual(simple.artist,"郁可唯")
        fields.title = "02 - 甲、乙 & 丙 - 遠航星的告別（游戏原声 OST）"
        let plan = LyricQuery(fields)
        XCTAssertEqual(plan.clean.title,"远航星的告别")
        XCTAssertTrue(plan.steps.contains { $0.1["artist_name"] == "乙" })
        XCTAssertEqual(plan.steps.first(where: { $0.1["q"] != nil })?.1["q"],"远航星的告别")
        for version in ["（翻唱）"," (Live)"," DJ版","【现场版】"] {
            fields.title = "时间煮雨" + version
            XCTAssertEqual(LyricQuery(fields).clean.title,"时间煮雨")
        }
    }

    @MainActor func testRejectedVersusEmptyAndNetwork() async throws {
        let song = SongFields(AudioTags(title:"远航星的告别",artist:"",album:"",duration:225))
        let requests = Requests()
        let service = Discovery { url,_ in
            _ = await requests.append(url)
            if url.absoluteString.contains("?q=") {
                return Data(#"[{"name":"Voyaging Star's Farewell 远航星的告别","syncedLyrics":"[999999:00]bad","plainLyrics":"星"}]"#.utf8)
            }
            return Data(#"[{"trackName":"远航星的告别","plainLyrics":"  "}]"#.utf8)
        }
        let result = try await service.lyrics(for:song,duration:225)
        let calls = await requests.urls
        XCTAssertEqual(calls.count,2)
        XCTAssertEqual(result.first?.lyricType,"纯文本")
        do {
            _ = try await Discovery { _,_ in Data(#"[{"trackName":"星"}]"#.utf8) }.lyrics(for:song,duration:0)
            XCTFail()
        } catch SearchFailure.filtered(let count) { XCTAssertEqual(count,2) }
        do {
            _ = try await Discovery { _,_ in throw URLError(.notConnectedToInternet) }.lyrics(for:song,duration:0)
            XCTFail()
        } catch let error as URLError { XCTAssertEqual(error.code,.notConnectedToInternet) }
    }

    @MainActor func testSwitchAndScoreWithoutDiscardingVersions() async throws {
        let calls = Requests()
        let broken = Discovery { url,_ in _ = await calls.append(url); throw SearchFailure.status(503) }
        let good = Discovery { _,_ in
            Data(#"[{"trackName":"时间煮雨 (翻唱)","duration":312,"plainLyrics":"甲"},{"trackName":"时间煮雨","artistName":"郁可唯","duration":247,"syncedLyrics":"[00:01]<00:01>甲<00:02>乙\n[00:01]AB"},{"trackName":"时间煮雨","artistName":"郁可唯","duration":247,"syncedLyrics":"[00:01]<00:01>甲<00:02>乙\n[00:01]AB"}]"#.utf8)
        }
        let pipeline = LyricsPipeline(sources:[.init(provider:good,priority:3),.init(provider:broken,priority:1),
                                               .init(provider:broken,priority:0,enabled:false)])
        let results = try await pipeline.lyrics(for:radio,duration:254.14)
        let urls = await calls.urls
        XCTAssertEqual(urls.count,1)
        XCTAssertEqual(results.count,2)
        let first = try XCTUnwrap(results.first)
        XCTAssertEqual(first.lyricType,"逐字 · 翻译")
        XCTAssertGreaterThan(first.score,try XCTUnwrap(results.last).score)
    }

    @MainActor func testAutomaticConsentCooldownAndOfflineConfirmation() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir)
        let file = dir.appendingPathComponent("Sea.wav")
        try TestTone.write(file)
        let track = try await db.add(file)
        let mock = Discovery { _,_ in Data(#"[{"trackName":"Sea","plainLyrics":"海"}]"#.utf8) }
        let batch = BatchSearch(provider:mock)
        defaults.set(true,forKey:MatchKind.lyrics.key)
        batch.enqueue([track],in:db,playback:true,defaults:defaults)
        XCTAssertTrue(batch.jobs.isEmpty)
        defaults.set(true,forKey:"autoSuggest")
        defaults.set(true,forKey:"autoPlayLyrics")
        batch.enqueue([track],in:db,playback:false,defaults:defaults)
        await batch.task?.value
        XCTAssertNil(try db.lyrics.book(track).active)
        let newBatch = BatchSearch(provider:mock)
        newBatch.enqueue([track],in:db,playback:true,defaults:defaults)
        XCTAssertTrue(newBatch.jobs.isEmpty)
        defaults.removeObject(forKey:"lyricAttempt-" + track.id.uuidString)
        newBatch.enqueue([track],in:db,playback:true,defaults:defaults)
        await newBatch.task?.value
        let hit = try XCTUnwrap(newBatch.jobs.first?.hits.first)
        try db.confirm(hit,for:track,keys:[],image:nil)
        let reopened = try LibraryRepository(directory:dir)
        let song = try XCTUnwrap(reopened.tracks.first)
        XCTAssertEqual(try reopened.lyrics.book(song).active?.raw,"海")
        try reopened.lyrics.add(LyricVersion(name:"修改",source:.edited,raw:"海浪"),to:song)
        defaults.removeObject(forKey:"lyricAttempt-" + song.id.uuidString)
        reopened.batch.enqueue([song],in:reopened,playback:true,defaults:defaults)
        XCTAssertTrue(reopened.batch.jobs.isEmpty)
        XCTAssertEqual(try reopened.lyrics.book(song).active?.raw,"海浪")
    }

    #if LIVE_LYRIC_PROBE && targetEnvironment(simulator)
    // Diagnostic only. No music files, library state or returned lyrics are logged.
    @MainActor func testLiveCatalogObservation() async throws {
        let key = MatchKind.lyrics.key
        let previous = UserDefaults.standard.object(forKey:key)
        defer { UserDefaults.standard.set(previous,forKey:key) }
        UserDefaults.standard.set(true,forKey:key)
        let service = Discovery()
        var incomplete = false
        for (index, query) in [radio,SongFields(AudioTags(title:"远航星的告别",artist:"",album:"",duration:225))].enumerated() {
            do {
                let items = try await service.lyrics(for:query,duration:query.title == radio.title ? 254.14 : 225)
                print("LIVE_LRCLIB case=\(index + 1) HTTP 200 usable=\(items.count) best=\(items.first?.score ?? 0)")
                incomplete = incomplete || items.isEmpty
            } catch {
                print("LIVE_LRCLIB case=\(index + 1) error=\(String(describing: type(of: error)))")
                incomplete = true
                if case SearchFailure.limited = error { break }
            }
        }
        if incomplete { throw XCTSkip("Live service incomplete. See LIVE_LRCLIB diagnostics.") }
    }
    #endif
}
