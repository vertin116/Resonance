import XCTest
import AVFoundation
@testable import Resonance

final class SyncTests: XCTestCase {
    func testCalibrationAndPrecision() throws {
        let raw = "[offset:100]\n[00:01.10]<00:01.100>向<00:01.501>前<00:02>\n[00:01.10]Forward\n[01:41.100]终点"
        let doc = try LyricsParser.parse(raw)
        var tuning = Calibration(advance:0.2)
        XCTAssertEqual(Karaoke.voices(try tuning.apply(doc),at:0.801),[0])
        tuning.advance = -0.2
        XCTAssertTrue(Karaoke.voices(try tuning.apply(doc),at:1.19).isEmpty)
        try tuning.fit(1,101,heardA:1.3,heardB:102.3)
        XCTAssertEqual(tuning.scale,1.01,accuracy:1e-9)
        tuning.shifts[0] = 0.2
        let moved = try tuning.apply(doc)
        XCTAssertEqual(moved.lines[0].words[1].start-moved.offset,1.5+0.401*1.01,accuracy:1e-9)
        let restored = try LyricsParser.parse(moved.timedExport())
        XCTAssertEqual(restored.lines[0].translation,"Forward")
        XCTAssertEqual(restored.lines[0].words[0].start,1.5,accuracy:1e-9)
        XCTAssertThrowsError(try tuning.fit(1,101,heardA:2,heardB:123))
        XCTAssertTrue(Karaoke.estimate(LyricsLine(text:"走走走走走",start:0,end:2),next:nil).isEmpty)
        let long = LyricsDocument(lines:(0..<7200).map { LyricsLine(text:"A",start:Double($0),end:Double($0+1)) })
        var errors = [Double]()
        for i in 1..<7200 {
            let sample = ceil(Double(i)/0.0167)*0.0167
            XCTAssertEqual(Karaoke.voices(long,at:sample).first,i)
            errors.append((sample-Double(i))*1000)
        }
        metrics("virtual-2h",errors)
    }

    private func metrics(_ name: String,_ values:[Double]) {
        let sorted = values.sorted()
        guard let maximum = sorted.last else { return XCTFail("Missing samples for \(name)") }
        print("SYNC_METRIC",name,"n",sorted.count,"mean",values.reduce(0,+)/Double(values.count),
              "max",maximum,"p95",sorted[Int(ceil(0.95*Double(values.count)))-1])
    }

    func testPulseMarkers() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"SyncSamples",withExtension:"json"))
        let files = try JSONDecoder().decode([String:Data].self,from:Data(contentsOf:url))
        XCTAssertEqual(files.count,8)
        let folder = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:folder) }
        let doc = try LyricsParser.parse("[00:00.250]A\n[00:01.000]B\n[00:01.750]C")
        for (name,bytes) in files {
            var file = folder.appendingPathComponent(name)
            try bytes.write(to:file)
            if name.hasSuffix(".ogg") {
                let pcm = file.appendingPathExtension("caf")
                try OggPlayback.render(file,to:pcm,opus:name == "opus.ogg",rate:48000,channels:1,duration:2)
                file = pcm
            }
            let audio = try AVAudioFile(forReading:file)
            let format = audio.processingFormat
            let block = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:120000))
            try audio.read(into:block)
            let samples = try XCTUnwrap(block.floatChannelData)[0]
            var errors = [Double]()
            for line in doc.lines {
                let start = try XCTUnwrap(line.start)
                let lo = Int((start-0.1)*format.sampleRate)
                let hi = min(Int(block.frameLength),Int((start+0.15)*format.sampleRate))
                let index = try XCTUnwrap((lo..<hi).first { abs(samples[$0]) > 0.15 },name)
                errors.append(abs(Double(index)/format.sampleRate-start)*1000)
            }
            metrics(name,errors)
            XCTAssertLessThan(errors.max() ?? 999,50,name)
        }
    }

    @MainActor func testOutputSeparation() {
        let engine = AudioPlaybackEngine()
        let first = UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey:"sync.route."+first) }
        engine.selectOutput(first,type:"A")
        engine.setAdvance(-0.23)
        engine.selectOutput(UUID().uuidString,type:"B")
        XCTAssertEqual(engine.deviceAdvance,0)
        engine.selectOutput(first,type:"A")
        XCTAssertEqual(engine.deviceAdvance,-0.23)
        engine.setAdvance(0)
        XCTAssertEqual(engine.deviceAdvance,0)
    }

    @MainActor func testSeekAndReload() async throws {
        let folder = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:folder) }
        let url = folder.appendingPathComponent("Seek.wav")
        try TestTone.write(url,seconds:12)
        let db = try LibraryRepository(directory:folder)
        let track = try await db.add(url)
        let version = LyricVersion(name:"A",source:.edited,raw:"[00:02.000]First")
        try db.lyrics.add(version,to:track)
        var book = try db.lyrics.book(track)
        let key = Calibration.key(version,song:track.id)
        book.calibrations = [key:Calibration(advance:0.25)]
        try db.lyrics.write(book,for:track)
        let saved = try db.lyrics.book(track)
        XCTAssertEqual(saved.calibrations?[key]?.advance,0.25)
        var other = version
        other.id = UUID()
        XCTAssertNil(saved.calibrations?[Calibration.key(other,song:track.id)])
        let engine = AudioPlaybackEngine()
        engine.load(url,autoplay:true)
        defer { engine.clear() }
        for _ in 0..<200 where engine.mediaTime < 0.1 { try await Task.sleep(for:.milliseconds(25)) }
        engine.pause()
        let t = engine.mediaTime
        try await Task.sleep(for:.milliseconds(200))
        XCTAssertEqual(t,engine.mediaTime,accuracy:0.01)
        var errors = [Double]()
        for value in [3.007,1.431,6.333,0.913] {
            engine.seek(8)
            engine.seek(value)
            for _ in 0..<200 where engine.seeking { try await Task.sleep(for:.milliseconds(15)) }
            errors.append(abs(engine.mediaTime-value)*1000)
        }
        metrics("seek",errors)
        XCTAssertLessThan(errors.max() ?? 999,50)
        engine.play()
        for _ in 0..<100 where engine.mediaTime < 1.1 { try await Task.sleep(for:.milliseconds(20)) }
        XCTAssertGreaterThan(engine.mediaTime,1.05)
    }
}
