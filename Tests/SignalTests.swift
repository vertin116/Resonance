import AVFoundation
import XCTest
@testable import Resonance

final class SignalTests: XCTestCase {
    @MainActor func testLiveTap() async throws {
        let folder = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:folder) }
        let file = folder.appendingPathComponent("Signal.wav")
        try TestTone.write(file,seconds:8,frequency:1000)
        let asset = AudioTags.asset(file)
        let tracks = try await asset.loadTracks(withMediaType:.audio)
        let item = AVPlayerItem(asset:asset)
        let unit = SignalProcessor()
        unit.gain(-6)
        XCTAssertTrue(unit.attach(item,track:try XCTUnwrap(tracks.first)))
        let player = AVPlayer(playerItem:item)
        defer { player.pause() }
        player.play()
        for _ in 0..<200 where unit.status(3) < 4096 || player.currentTime().seconds < 0.15 {
            try await Task.sleep(for:.milliseconds(25))
        }
        print("AUDIO_TAP",unit.status(0),unit.status(1),unit.status(2),unit.status(3))
        XCTAssertGreaterThan(unit.status(1),0)
        XCTAssertEqual(20*log10(unit.status(2)/unit.status(1)),-6,accuracy:0.05)
        XCTAssertGreaterThan(player.currentTime().seconds,0)
    }

    private func tone(_ hz: Double,_ amplitude: Double = 0.1) -> [Float] {
        (0..<48000).map { Float(amplitude*sin(2*Double.pi*hz*Double($0)/48000)) }
    }
    private func db(_ output:[Float],_ input:[Float]) -> Double {
        func energy(_ x:[Float]) -> Double { x.suffix(24000).reduce(0.0) { $0+Double($1)*Double($1) } }
        return 10*log10(energy(output)/energy(input))
    }
    func testBank() throws {
        let unit = SignalProcessor()
        let wave = tone(1000)
        var state = Effects()
        state.eq.gains[5] = 6
        unit.configure(state,GainTags())
        XCTAssertEqual(unit.process(wave),wave)
        state.active = true
        state.equalize = true
        state.eq.gains[5] = 0
        unit.configure(state,GainTags())
        XCTAssertEqual(unit.process(wave),wave)
        for hz in Equalizer.centers {
            var eq = Equalizer()
            eq.gains[try XCTUnwrap(Equalizer.centers.firstIndex(of:hz))] = 6
            state.eq = eq
            unit.configure(state,GainTags())
            let x = tone(Double(hz))
            let y = unit.process(x)
            let level = db(y,x)
            print("DSP_BAND",hz,level)
            XCTAssertEqual(level,6,accuracy:0.05)
        }
        state.eq.gains = [0,0,0,0,4,6,4,0,0,0]
        unit.configure(state,GainTags())
        let combined = db(unit.process(wave),wave)
        let expected = state.eq.response(48000,1000)
        print("DSP_SUM",combined,expected,state.eq.headroom(48000))
        XCTAssertGreaterThan(combined,6)
        XCTAssertEqual(combined,expected,accuracy:0.05)
        state.eq.parametric = true
        for kind in FilterKind.allCases {
            state.eq.bands = [Band(kind:kind,frequency:1200,gain:5,q:0.8)]
            unit.configure(state,GainTags())
            let result = db(unit.process(wave),wave)
            print("DSP_PEQ",kind.rawValue,result)
            XCTAssertEqual(result,state.eq.response(48000,1000),accuracy:0.05)
        }
        XCTAssertEqual(state.eq.response(2000,300),0,accuracy:0.001)
        state.equalize = false
        state.eq.preamp = -8
        unit.configure(state,GainTags())
        XCTAssertEqual(db(unit.process(wave),wave),-8,accuracy:0.02)
        state.eq.preamp = 6
        state.soft = true
        unit.configure(state,GainTags())
        _ = unit.process(wave)
        let hot = unit.process(tone(1000,0.95))
        print("DSP_PEAK",unit.status(9),unit.status(2),unit.status(10))
        XCTAssertEqual(unit.status(10),1)
        XCTAssertLessThan(try XCTUnwrap(hot.max()),1)
        XCTAssertGreaterThan(try XCTUnwrap(hot.max()),0.9)
    }

    @MainActor func testTaggedContainersAndPlayback() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"GainSamples",withExtension:"json"))
        let samples = try JSONDecoder().decode([String:Data].self,from:Data(contentsOf:url))
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir)
        let owner = PlaybackCoordinator(db)
        let engine = owner.engine
        let old = engine.effects
        defer { engine.clear(); engine.effects = old }
        engine.effects = Effects(active:true,mode:.track)
        XCTAssertEqual(samples.count,5)
        for (name,bytes) in samples {
            let file = dir.appendingPathComponent(name)
            try bytes.write(to:file)
            let tags = GainTags.read(file)
            XCTAssertEqual(tags.track,-4,name)
            XCTAssertEqual(tags.album,-2,name)
            if name != "opus.ogg" {
                XCTAssertEqual(tags.peak,0.75,name)
                XCTAssertEqual(tags.albumPeak,0.88,name)
            }
            let song = try await db.add(file)
            owner.play([song],at:0)
            for _ in 0..<180 where engine.mediaTime < 0.35 { try await Task.sleep(for:.milliseconds(25)) }
            let unit = try XCTUnwrap(engine.processor,name)
            print("DSP_FORMAT",name,unit.status(0),unit.status(3),unit.status(11),engine.mediaTime)
            XCTAssertGreaterThan(engine.mediaTime,0.2,name)
            XCTAssertGreaterThan(unit.status(3),0,name)
            XCTAssertEqual(unit.status(11),-4,name)
            engine.pause()
        }
    }

    func testFFT() {
        let a = tone(937.5,0.5)
        let b = tone(3000,0.25)
        let input = zip(a,b).prefix(2048).map { $0.0+$0.1 }
        let bins = SignalProcessor.fft(input)
        let index = bins.firstIndex(of:bins.max() ?? 0) ?? -1
        print("DSP_FFT",index,bins[40],bins[128])
        XCTAssertEqual(index,40)
        XCTAssertEqual(bins[40],0.5,accuracy:0.001)
        XCTAssertEqual(bins[128],0.25,accuracy:0.001)
        XCTAssertEqual(SignalProcessor.fft(Array(repeating:0,count:2048)).max(),0)
    }

    func testGainAndStorage() throws {
        var data = ContainerTags()
        data.set("REPLAYGAIN_TRACK_GAIN","-4.5 dB")
        data.set("REPLAYGAIN_ALBUM_GAIN","+6 dB")
        data.set("REPLAYGAIN_ALBUM_PEAK","0.95")
        let tags = GainTags(data)
        XCTAssertEqual(tags.correction(.track,trim:0,protect:true),-4.5)
        XCTAssertEqual(tags.correction(.album,trim:0,protect:true),-20*log10(0.95),accuracy:0.001)
        XCTAssertEqual(GainTags().correction(.track,trim:9,protect:false),0)
        data.codec = "Opus"
        data.set("R128_TRACK_GAIN","-1536")
        XCTAssertEqual(GainTags(data).track,-1)
        let unit = SignalProcessor()
        var settings = Effects()
        settings.active = true
        settings.mode = .track
        unit.configure(settings,tags)
        let x = tone(500)
        let measured = db(unit.process(x),x)
        print("DSP_RG",measured)
        XCTAssertEqual(measured,-4.5,accuracy:0.01)
        let name = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { store.removePersistentDomain(forName:name) }
        settings.eq = SoundPreset.stock[1].eq
        settings.save(store)
        XCTAssertEqual(Effects.read(store),settings)
        XCTAssertTrue(SoundPreset.stock.allSatisfy { $0.eq.valid })
    }

    @MainActor func testScan() async throws {
        let root = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:root) }
        let url = root.appendingPathComponent("scan.wav")
        try TestTone.write(url,frequency:1000)
        let result = try await LoudnessResult.scan(url)
        print("DSP_SCAN",result.lufs,result.peak)
        XCTAssertEqual(result.lufs,-37,accuracy:0.3)
        XCTAssertEqual(result.peak,0.02,accuracy:0.001)
        XCTAssertEqual(LoudnessResult.read(url).measured,result.lufs)
    }

    @MainActor func testPlayerPathAndTimer() async throws {
        let dir = try PackageFiles.scratch()
        defer { try? FileManager.default.removeItem(at:dir) }
        let db = try LibraryRepository(directory:dir)
        let owner = PlaybackCoordinator(db)
        let engine = owner.engine
        let old = engine.effects
        defer { engine.clear(); engine.effects = old }
        let file = dir.appendingPathComponent("Tone.wav")
        try TestTone.write(file,seconds:14,frequency:1000)
        let song = try await db.add(file)
        engine.effects.active = true
        engine.effects.equalize = true
        engine.effects.eq.gains[5] = 6
        owner.play([song],at:0)
        for _ in 0..<250 where engine.mediaTime < 0.4 { try await Task.sleep(for:.milliseconds(20)) }
        let dsp = try XCTUnwrap(engine.processor)
        print("DSP_LIVE",engine.signalState,dsp.status(0),dsp.status(1),dsp.status(2),engine.mediaTime)
        XCTAssertEqual(20*log10(dsp.status(2)/dsp.status(1)),6,accuracy:0.2)
        owner.sleep.afterTrack(song.id)
        owner.step(natural:true)
        XCTAssertFalse(engine.wantsPlayback)
        owner.sleep.schedule(seconds:10,player:owner,fade:false)
        owner.sleep.cancel()
        XCTAssertNil(owner.sleep.deadline)
        engine.play()
        owner.sleep.schedule(seconds:1,player:owner,fade:false)
        try await Task.sleep(for:.milliseconds(1300))
        XCTAssertFalse(engine.wantsPlayback)
        XCTAssertNil(owner.sleep.deadline)
    }
}
