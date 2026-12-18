import XCTest
import MediaPlayer
import AVFoundation
@testable import Resonance

final class SystemPlaybackTests: XCTestCase {
    @MainActor
    func testSessionNotificationBridgeAndQueueContinuity() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try LibraryRepository(directory: dir,transientStore:true)
        let url = dir.appendingPathComponent("bridge.wav")
        try TestTone.write(url, seconds: 12)
        let song = try await db.add(url)
        let player = PlaybackCoordinator(db)
        player.installSystemControls()
        player.installSystemControls()
        player.play([song], at: 0)
        let id = player.queue.current
        player.enqueue(song, next: true)
        player.enqueue(song, next: false)
        player.moveUpcoming([0], to: 2)
        player.removeUpcoming([0])
        XCTAssertEqual(id, player.queue.current)
        XCTAssertTrue(player.engine.wantsPlayback)
        let session = AVAudioSession.sharedInstance()
        let nc = NotificationCenter.default
        nc.post(name: AVAudioSession.interruptionNotification, object: session,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        XCTAssertTrue(player.interruption.requested)
        XCTAssertFalse(player.engine.wantsPlayback)
        player.stopForUser()
        nc.post(name: AVAudioSession.interruptionNotification, object: session,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                           AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        XCTAssertFalse(player.engine.wantsPlayback)
        player.toggle()
        nc.post(name: AVAudioSession.routeChangeNotification, object: session,
                userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        XCTAssertFalse(player.engine.wantsPlayback)
        XCTAssertEqual(player.engine.status, .paused)
    }

    @MainActor
    func testFavoritesSurviveReopen() async throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Three on-disk containers can outlive the test via Core Data's autorelease pool.
        // Clean media here. Leave SQLite and its sidecars to the ephemeral simulator sandbox.
        defer { try? FileManager.default.removeItem(at:dir.appendingPathComponent("Media")) }
        let db = try LibraryRepository(directory: dir)
        let source = dir.appendingPathComponent("like.wav")
        defer { try? FileManager.default.removeItem(at:source) }
        try TestTone.write(source)
        let song = try await db.add(source)
        try db.favorite(song)
        XCTAssertTrue(try LibraryRepository(directory: dir).liked.contains(song.id))
        try db.favorite(song)
        XCTAssertTrue(try LibraryRepository(directory: dir).liked.isEmpty)
    }

    func testInterruptionRequiresBothIntentAndPermission() {
        for playing in [true, false] {
            for permission in [true, false] {
                var policy = ResumePolicy()
                policy.begin(wasPlaying: playing)
                policy.begin(wasPlaying: false)
                XCTAssertEqual(policy.end(allowed: permission), playing && permission)
                XCTAssertFalse(policy.end(allowed: true))
            }
        }
        var policy = ResumePolicy()
        policy.begin(wasPlaying: true)
        policy.cancel()
        XCTAssertFalse(policy.end(allowed: true))
    }

    func testTimeRateAndIdentity() {
        for active in [true, false] {
            let values = MediaSnapshot(title: "共鸣", artist: "A", album: "B", duration: 60,
                                       seconds: 12.5, playing: active).fields
            XCTAssertEqual(values[MPMediaItemPropertyTitle] as? String, "共鸣")
            XCTAssertEqual(values[MPMediaItemPropertyArtist] as? String, "A")
            XCTAssertEqual(values[MPMediaItemPropertyAlbumTitle] as? String, "B")
            XCTAssertEqual(values[MPMediaItemPropertyPlaybackDuration] as? Double, 60)
            XCTAssertEqual(values[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 12.5)
            XCTAssertEqual(values[MPNowPlayingInfoPropertyPlaybackRate] as? Double, active ? 1 : 0)
        }
    }
}
