import XCTest
@testable import Resonance

final class ResourceTests:XCTestCase {
    func testCreditsAndVersions() {
        let raw = SongFields(AudioTags(title:"牽絲戲",artist:"银临",album:"牵丝戏",duration:239))
        let query = ResourceMatch.query(raw,stem:"银临 _ Aki阿杰 - 牵丝戏_H")
        XCTAssertEqual(ResourceMatch.singers(query.artist),["银临","aki阿杰"])
        XCTAssertEqual(raw.artist,"银临")
        for suffix in ["_H","_HQ","_SQ","_320K","_FLAC","_无损"] {
            XCTAssertEqual(ResourceMatch.clean("现场版" + suffix),"现场版")
        }
        XCTAssertEqual(ResourceMatch.clean("Plan H"),"Plan H")
        var candidate = query
        candidate.artist = "Aki阿杰、銀臨"
        XCTAssertTrue(ResourceMatch.same(query,candidate))
        for version in [" Live"," Remix"," Acoustic"," Instrumental"," 伴奏"," 翻唱"," 现场版"," 重制版"] {
            candidate.title = query.title + version
            XCTAssertFalse(ResourceMatch.same(query,candidate))
        }
        candidate = query
        candidate.artist = "其他歌手"
        XCTAssertFalse(ResourceMatch.same(query,candidate))
        candidate = query
        candidate.album = "其他专辑"
        XCTAssertFalse(ResourceMatch.sharedAlbum([query,candidate]))
        XCTAssertFalse(ResourceMatch.same(query,candidate))
    }

    func testBackoffDates() {
        XCTAssertEqual(PublicCatalog.retryDelay("120"),120)
        XCTAssertEqual(PublicCatalog.retryDelay("invalid"),15)
        XCTAssertEqual(PublicCatalog.retryDelay("Thu, 01 Jan 1970 00:01:00 GMT",now:Date(timeIntervalSince1970:0)),60)
    }

    @MainActor func testResourceWiFiAndCancel() async throws {
        let dir = try PackageFiles.scratch()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let file = dir.appendingPathComponent("Tone.wav")
        try TestTone.write(file,seconds:1)
        let song = try await db.add(file)
        for key in ["autoSuggest","resourceWifi",MatchKind.lyrics.key] { defaults.set(true,forKey:key) }
        let batch = BatchSearch(provider:Discovery { _,_ in throw URLError(.notConnectedToInternet) })
        batch.wifiCheck = { false }
        batch.enqueue([song],in:db,playback:false,defaults:defaults)
        await batch.task?.value
        XCTAssertEqual(batch.jobs.first?.status,TransferError.wifi.localizedDescription)
        XCTAssertEqual(batch.failed.count,1)
        XCTAssertNil(try db.lyrics.book(song).active)
        batch.wifiCheck = { true }
        batch.enqueue([song],in:db,playback:false,defaults:defaults)
        batch.paused = true
        await Task.yield()
        XCTAssertTrue(batch.resumable)
        batch.task?.cancel()
        await batch.task?.value
        XCTAssertFalse(batch.resumable)
        XCTAssertNil(try db.lyrics.book(song).active)
    }

    func testReleaseGuard() {
        let query = SongFields(AudioTags(title:"Sea",artist:"North",album:"Sky",duration:90))
        var hit = MetadataCandidate(fields:query,source:"MusicBrainz",duration:90,release:UUID(),score:95)
        XCTAssertTrue(ResourceMatch.cover([hit],query:query,duration:90))
        XCTAssertFalse(ResourceMatch.cover([hit],query:query,duration:98))
        let other = hit
        hit.release = UUID()
        XCTAssertFalse(ResourceMatch.cover([hit,other],query:query,duration:90))
        hit.score = 94
        XCTAssertFalse(ResourceMatch.cover([hit],query:query,duration:90))
    }

    @MainActor func testResourceContainers() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let bundle = Bundle(for:ResourceTests.self)
        let url = try XCTUnwrap(bundle.url(forResource:"ResourceFixtures",withExtension:"json"))
        let inputs = try JSONDecoder().decode([String:Data].self,from:Data(contentsOf:url))
        XCTAssertEqual(inputs.count,8)
        let db = try LibraryRepository(directory:dir,transientStore:true)
        for (name,bytes) in inputs.sorted(by:{ $0.key < $1.key }) {
            let file = dir.appendingPathComponent(name)
            try bytes.write(to:file)
            let song = try await db.add(file)
            XCTAssertTrue(song.hasArt,name)
            let document = try XCTUnwrap(db.lyrics.book(song).active?.document(),name)
            XCTAssertTrue(document.timed,name)
            XCTAssertEqual(document.lines.first?.text,"晨光 Morning",name)
            XCTAssertEqual(try Data(contentsOf:file),bytes)
            print("RESOURCE_FIXTURE",name,song.hasArt,document.lines.count)
        }
        let stats = await db.inventory()
        XCTAssertEqual(stats.covers.count,8)
        XCTAssertEqual(stats.lyrics.count,8)
        XCTAssertTrue(stats.words.isEmpty)
    }

    func testID3SyncAndDamage() {
        let body = Data([3,101,110,103,2,1,0,65,0,0,0,3,232])
        let frame = Data("SYLT".utf8) + Data([0,0,0,UInt8(body.count),0,0]) + body
        var tags = ContainerTags()
        tags.readID3(Data([73,68,51,3,0,0,0,0,0,UInt8(frame.count)]) + frame)
        XCTAssertEqual(tags["SYNCEDLYRICS"],"[00:01.000]A")
        tags.readID3(Data([0]))
        tags.parsePicture(Data([1,2,3]))
        XCTAssertTrue(tags.malformedTag)
        XCTAssertTrue(tags.malformedPicture)
    }

    @MainActor func testLocalResourcesAndRestore() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let wav = dir.appendingPathComponent("Sea_H.wav")
        try TestTone.write(wav,seconds:2)
        let song = try await db.add(wav)
        let id = song.id
        let lrc = dir.appendingPathComponent("Sea.lrc")
        try "[00:00]Sail".write(to:lrc,atomically:true,encoding:.utf8)
        let jpg = dir.appendingPathComponent("Sea.png")
        try DemoLibrary.artwork(0).write(to:jpg)
        let result = await ImportModel().run([wav,lrc,jpg],into:db,resourcesOnly:true)
        XCTAssertEqual(result.lyrics,1,result.text)
        XCTAssertEqual(result.covers,1,result.text)
        let inventory = await db.inventory()
        XCTAssertTrue(inventory.covers.contains(id))
        XCTAssertTrue(inventory.lyrics.contains(id))
        XCTAssertTrue(inventory.words.isEmpty)
        let edit = LyricVersion(name:"Edit",source:.edited,raw:"Own words")
        try db.lyrics.add(edit,to:song)
        try await db.rescan(song)
        XCTAssertEqual(db.tracks.map(\.id),[id])
        XCTAssertEqual(try db.lyrics.book(song).active?.id,edit.id)
        db.batch.jobs = [.init(song:id,kind:.metadata,query:db.query(song),duration:2,queued:true)]
        db.batch.save(db)
        let fresh = BatchSearch()
        fresh.restore(db)
        XCTAssertTrue(fresh.resumable)
        XCTAssertEqual(fresh.jobs.first?.song,id)
    }

    @MainActor func testUndoAndShare() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir,transientStore:true)
        let data = DemoLibrary.artwork(0)
        for i in 0...1 {
            let file = dir.appendingPathComponent("Track\(i).wav")
            try TestTone.write(file,seconds:1,frequency:Double(400+i))
            let song = try await db.add(file)
            let name = try db.assignCover(data,to:song)
            db.batch.record(song,MetadataCandidate(fields:db.query(song),source:"test"),undo:name,db:db)
        }
        XCTAssertEqual(db.sharedImages.count,1)
        let receipt = try XCTUnwrap(db.batch.receipts.first)
        db.batch.undo(receipt,in:db)
        let stats = await db.inventory()
        XCTAssertEqual(stats.covers.count,1)
        XCTAssertFalse(stats.covers.contains(receipt.song))
        XCTAssertEqual(db.tracks.count,2)
    }
}
