import XCTest
import Network
@testable import Resonance

final class UpgradeTests: XCTestCase {
    func testRealAndEstimatedWords() throws {
        let doc = try LyricsParser.parse("[00:00]<00:00>风<00:02>过<00:03>\n[00:07]海面")
        let word = try XCTUnwrap(doc.lines.first?.words.first)
        XCTAssertEqual(Karaoke.progress(word,at:1),0.5)
        XCTAssertTrue(Karaoke.longNote(word,estimated:false))
        XCTAssertFalse(Karaoke.longNote(word,estimated:true))
        var inferred = word
        inferred.inferredEnd = true
        XCTAssertFalse(Karaoke.longNote(inferred,estimated:false))
        XCTAssertTrue(Karaoke.gap(doc,time:4))
        XCTAssertFalse(Karaoke.gap(doc,time:1))
        let effects = LyricEffects(lift:2,wave:1)
        let paused = effects.displacement(word,at:1)
        XCTAssertEqual(paused,effects.displacement(word,at:1))
        XCTAssertGreaterThan(paused,effects.displacement(word,at:2.3))
        let line = LyricsLine(text:"等风来，Hello 👩🏽‍💻 e\u{301}",start:1)
        let estimated = Karaoke.estimate(line,next:LyricsLine(text:"Tomorrow",start:5))
        XCTAssertEqual(estimated.map(\.text).joined(),line.text)
        XCTAssertTrue(line.words.isEmpty)
        XCTAssertTrue(Karaoke.estimate(line,next:nil).isEmpty)
        XCTAssertTrue(Karaoke.estimate(line,next:LyricsLine(text:"下一句",start:25)).isEmpty)
        XCTAssertTrue(Karaoke.estimate(line,next:LyricsLine(text:line.text,start:4)).isEmpty)
    }

    func testMixedModesAndOverlappingVoices() throws {
        let doc = try LyricsParser.parse("""
        <tt xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body>
          <p begin="0s" end="4s" ttm:agent="a"><span begin="0s" end="2s">Blue</span> <span begin="2s" end="4s">sky</span></p>
          <p begin="1s" end="3s" ttm:agent="b">暮色正浓</p>
        </body></tt>
        """)
        XCTAssertEqual(Karaoke.voices(doc,at:2),[1,0])
        XCTAssertEqual(Karaoke.voices(doc,at:3),[0])
        XCTAssertEqual(Karaoke.voices(doc,at:4),[])
        XCTAssertEqual(Karaoke.voices(doc,at:0),[0])
        let a = doc.lines[0], b = doc.lines[1]
        XCTAssertEqual(a.words.map(\.text).joined(),"Blue sky")
        XCTAssertEqual(Karaoke.timeline(a,next:b,enabled:true,estimateAllowed:true).0,.timed)
        XCTAssertEqual(Karaoke.timeline(a,next:b,enabled:false,estimateAllowed:true).0,.line)
        XCTAssertEqual(Karaoke.timeline(b,next:nil,enabled:true,estimateAllowed:true).0,.estimate)
        XCTAssertEqual(Karaoke.timeline(b,next:nil,enabled:true,estimateAllowed:false).0,.line)
        let first = try XCTUnwrap(a.words.first)
        XCTAssertEqual(Karaoke.progress(first,at:0.5),0.25)
        XCTAssertEqual(Karaoke.progress(first,at:1.5),0.75)
        XCTAssertEqual(Karaoke.progress(first,at:0),0)
    }

    @MainActor func testBatchMetadataAndCacheProtection() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir)
        let player = PlaybackCoordinator(db)
        for i in 0...1 {
            let url = dir.appendingPathComponent("Example\(i).wav")
            try TestTone.write(url,frequency:Double(200+i))
            _ = try await db.add(url)
        }
        let songs = db.tracks
        for song in songs {
            var fields = db.values(song)
            fields.genre = "Chamber"
            try db.edit(song,fields:fields)
        }
        let rules = SmartList(name:"Selections",rules:[SmartCondition(field:.genre,value:"chamber"),SmartCondition(field:.never)])
        XCTAssertEqual(rules.songs(db,status:[:]).count,2)
        player.play(songs,at:0)
        player.stopForUser()
        for song in songs {
            try Data(repeating:0,count:2048).write(to:OggPlayback.cache(db.original(song)))
        }
        await StorageStats.trim(player,bytes:0)
        XCTAssertTrue(FileManager.default.fileExists(atPath:OggPlayback.cache(db.original(songs[0])).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:OggPlayback.cache(db.original(songs[1])).path))
        for song in songs { XCTAssertEqual(try PackageFiles.hash(db.original(song)),song.contentDigest) }
        player.engine.clear()
    }

    func testUnsafePathsAndLimits() throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        for name in ["../x","A/../x","/a","a\\b","a:b","a//b","a\0b",".resonance"] {
            XCTAssertThrowsError(try PackageFiles.destination(name,under:dir))
        }
        XCTAssertThrowsError(try PackageFiles.check(size:999999,compressed:1,remaining:Int64.max))
        XCTAssertThrowsError(try PackageFiles.check(size:200,compressed:200,remaining:100))
        XCTAssertThrowsError(try PackageFiles.check(size:3_000_000_000,compressed:3_000_000_000,remaining:Int64.max))
        let invalid = try PackageFiles.fixture(dir,unsafe:true)
        XCTAssertThrowsError(try PackageFiles.unpack(invalid,into:dir))
        let corrupt = dir.appendingPathComponent("broken.zip")
        try Data("not a zip".utf8).write(to:corrupt)
        XCTAssertThrowsError(try PackageFiles.unpack(corrupt,into:dir))
        XCTAssertFalse(LocalTransfer.privateIP("8.8.8.8"))
        XCTAssertTrue(LocalTransfer.privateIP("192.168.1.2"))
        let denied = Data("POST /upload HTTP/1.1\r\nHost: phone\r\nOrigin: https://other.invalid\r\nContent-Length: 1".utf8)
        XCTAssertThrowsError(try UploadHeader(denied,host:"phone"))
    }

    @MainActor func testZIPAndDuplicateChoices() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir)
        try DemoLibrary.artwork(0).write(to:dir.appendingPathComponent("cover.jpg"))
        let zip = try PackageFiles.fixture(dir)
        let model = ImportModel()
        let result = await model.run([zip],into:db)
        XCTAssertEqual(result.songs,1,result.text)
        XCTAssertEqual(result.lyrics,1,result.text)
        XCTAssertEqual(result.covers,1,result.text)
        let song = try XCTUnwrap(db.tracks.first)
        XCTAssertNotNil(try db.lyrics.book(song).active)
        let wav = dir.appendingPathComponent("Harbor.wav")
        let duplicate = await model.run([wav],into:db)
        XCTAssertEqual(duplicate.duplicates,1)
        let kept = try await db.add(wav,policy:.keep)
        XCTAssertEqual(kept.contentDigest,song.contentDigest)
        XCTAssertNotEqual(kept.id,song.id)
        try TestTone.write(wav,frequency:777)
        let other = try await db.add(wav)
        XCTAssertNotEqual(other.contentDigest,song.contentDigest)
        let list = SmartList(name:"收藏",rules:[SmartCondition(field:.liked)])
        XCTAssertTrue(list.songs(db,status:[:]).isEmpty)
        try db.favorite(song)
        XCTAssertEqual(list.songs(db,status:[:]).first?.id,song.id)
        XCTAssertFalse(SmartCondition(field:.rate,value:"96000").accepts(song,db:db,lyrics:1,now:Date()))
    }

    @MainActor func testLogicalBackupRoundTrip() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir)
        let wav = dir.appendingPathComponent("Source.wav")
        try TestTone.write(wav)
        let song = try await db.add(wav)
        var fields = db.values(song)
        fields.title = "用户修订"
        try db.edit(song,fields:fields)
        try db.favorite(song)
        try db.record(song)
        let list = try db.create("晨光")
        try db.append([song],to:list)
        let version = LyricVersion(name:"个人",source:.edited,raw:"[00:01]Morning")
        try db.lyrics.add(version,to:song)
        let key = TranslationKey(song:song.id,version:version,target:"zh-Hans")
        try await db.lyrics.translations.save(TranslationRecord(key:key,source:"en",origin:.manual,lines:[0:"清晨"]))
        for full in [false,true] {
            let zip = dir.appendingPathComponent(UUID().uuidString+".zip")
            let folder = dir.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let index = try LibraryArchive(db,full:full)
            try await index.export(from:db.files,to:zip) { _ in }
            var preview = try await LibraryArchive.preview(zip,into:folder)
            let empty = try LibraryRepository(directory:dir.appendingPathComponent(UUID().uuidString))
            let rebuilt = try await empty.rebuild(preview,unpacked:folder,merge:false,links:full ? [] : [wav],
                                                  destination:dir.appendingPathComponent(UUID().uuidString)) { _ in }
            let copy = try XCTUnwrap(rebuilt.tracks.first)
            XCTAssertEqual(copy.id,song.id)
            XCTAssertEqual(copy.title,fields.title)
            XCTAssertEqual(copy.history.count,1)
            XCTAssertTrue(rebuilt.liked.contains(song.id))
            XCTAssertEqual(rebuilt.playlists.first?.ordered.first?.track?.id,song.id)
            XCTAssertEqual(try rebuilt.lyrics.book(copy).active?.id,version.id)
            let manual = try await rebuilt.lyrics.translations.read(key,manual:true)
            XCTAssertEqual(manual?.lines[0],"清晨")
            let merged = try await db.rebuild(preview,unpacked:folder,merge:true,links:[],
                                               destination:dir.appendingPathComponent(UUID().uuidString)) { _ in }
            XCTAssertEqual(merged.tracks.count,1)
            preview.schema = 99
            XCTAssertThrowsError(try preview.validate())
            preview.schema = 1
            preview.songs[0].hash = String(repeating:"0",count:64)
            do {
                _ = try await db.rebuild(preview,unpacked:folder,merge:false,links:[],
                                         destination:dir.appendingPathComponent(UUID().uuidString)) { _ in }
                XCTFail("Invalid archive accepted")
            } catch { XCTAssertEqual(db.tracks.first?.title,fields.title) }
        }
    }

    @MainActor func testLoopbackUpload() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir, transientStore:true)
        let model = ImportModel()
        var state = TransferStatus()
        let service = LocalTransfer { state = $0 } submit: { files in await model.run(files,into:db) }
        defer { service.stop() }
        service.start(loopback:true)
        for _ in 0..<100 where state.address.isEmpty { try await Task.sleep(for:.milliseconds(50)) }
        let host = state.address
        XCTAssertFalse(host.isEmpty,state.note)
        let session = URLSession(configuration:.ephemeral)
        func request(_ path: String, token: String, file: String, data: Data = Data()) async throws -> (Int,String) {
            var req = URLRequest(url:try XCTUnwrap(URL(string:host+path)))
            req.timeoutInterval = 15
            req.httpMethod = "POST"
            req.setValue(host,forHTTPHeaderField:"Origin")
            req.setValue(token,forHTTPHeaderField:"X-Resonance")
            req.setValue(file,forHTTPHeaderField:"X-File")
            req.httpBody = data
            let (response,info) = try await session.data(for:req)
            return ((info as? HTTPURLResponse)?.statusCode ?? 0,String(decoding:response,as:UTF8.self))
        }
        let invalid = try await request("/pair",token:"pair",file:"00000000")
        XCTAssertEqual(invalid.0,403)
        let auth = try await request("/pair",token:"pair",file:state.code)
        XCTAssertEqual(auth.0,200)
        let denied = try await request("/upload",token:"invalid",file:"Denied.wav",data:Data([1]))
        XCTAssertEqual(denied.0,403)
        let port = try XCTUnwrap(URL(string:host)?.port)
        let interrupted = NWConnection(host:"127.0.0.1",port:try XCTUnwrap(NWEndpoint.Port(rawValue:UInt16(port))),using:.tcp)
        interrupted.start(queue:.global())
        let header = "POST /upload HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nOrigin: \(host)\r\nX-Resonance: \(auth.1)\r\nX-File: Song.wav\r\nContent-Length: 1048576\r\n\r\npartial"
        interrupted.send(content:Data(header.utf8),completion:.contentProcessed { _ in })
        for _ in 0..<100 where state.name != "Song.wav" { try await Task.sleep(for:.milliseconds(30)) }
        XCTAssertEqual(state.name,"Song.wav")
        interrupted.cancel()
        try await Task.sleep(for:.milliseconds(450))
        XCTAssertTrue(db.tracks.isEmpty)
        // Retrying the same path must succeed, proving the partial file was removed.
        let wav = dir.appendingPathComponent("Song.wav")
        try TestTone.write(wav,seconds:36)
        let bytes = try Data(contentsOf:wav)
        XCTAssertGreaterThan(bytes.count,131072)
        let uploaded = try await request("/upload",token:auth.1,file:"Song.wav",data:bytes)
        XCTAssertEqual(uploaded.0,200)
        let sidecar = try await request("/upload",token:auth.1,file:"Song.lrc",data:Data("[00:00]Sail".utf8))
        XCTAssertEqual(sidecar.0,200)
        let result = try await request("/commit",token:auth.1,file:"none")
        XCTAssertEqual(db.tracks.count,1,result.1)
        let track = try XCTUnwrap(db.tracks.first)
        XCTAssertEqual(try db.lyrics.book(track).active?.raw,"[00:00]Sail")
        print("TRANSFER_LOOPBACK accepted audio bytes \(bytes.count) + lyric sidecar")
        service.advanceForTesting(601)
        for _ in 0..<30 where !state.address.isEmpty { try await Task.sleep(for:.milliseconds(50)) }
        XCTAssertTrue(state.address.isEmpty)
        XCTAssertTrue(state.note.contains("过期"))
    }
}
