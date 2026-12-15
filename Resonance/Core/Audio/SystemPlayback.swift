import AVFoundation
import MediaPlayer
import UIKit

struct ResumePolicy {
    private(set) var active = false
    private(set) var requested = false

    mutating func begin(wasPlaying: Bool) {
        if !active { requested = wasPlaying }
        active = true
    }

    mutating func cancel() { requested = false }

    mutating func end(allowed: Bool) -> Bool {
        defer { self = Self() }
        return active && requested && allowed
    }
}

struct MediaSnapshot {
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let seconds: Double
    let playing: Bool

    var fields: [String: Any] {
        [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: artist,
         MPMediaItemPropertyAlbumTitle: album, MPMediaItemPropertyPlaybackDuration: duration,
         MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, min(seconds, duration)),
         MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
         MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
    }
}

private final class Registrations {
    var observers: [NSObjectProtocol] = []
    var targets: [(MPRemoteCommand, Any)] = []
    deinit {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        for (command, token) in targets { command.removeTarget(token) }
    }
}

@MainActor final class SystemPlayback {
    private let registrations = Registrations()
    private weak var owner: PlaybackCoordinator?
    private var artwork: MPMediaItemArtwork?
    private(set) var artworkID: ArtworkKey?
    #if DEBUG
    private(set) var lastFields: [String: Any]?
    #endif
    private var artworkTask: Task<Void, Never>?

    private func apply(_ image: UIImage) {
        let provide: @Sendable (CGSize) -> UIImage = { _ in image }
        artwork = MPMediaItemArtwork(boundsSize: image.size, requestHandler: provide)
    }
    private var commands: [MPRemoteCommand] = []

    init(_ owner: PlaybackCoordinator) {
        self.owner = owner
        let center = MPRemoteCommandCenter.shared()
        bind(center.playCommand) { player, _ in
            if !player.engine.wantsPlayback { player.toggle() }
        }
        bind(center.pauseCommand) { player, _ in player.stopForUser() }
        bind(center.togglePlayPauseCommand) { player, _ in player.toggle() }
        bind(center.previousTrackCommand) { player, _ in player.step(back: true) }
        bind(center.nextTrackCommand) { player, _ in player.step() }
        bind(center.changePlaybackPositionCommand) { player, time in
            if let time, let song = player.current {
                player.engine.seek(min(time, song.duration))
            }
        }
        let session = AVAudioSession.sharedInstance()
        let nc = NotificationCenter.default
        registrations.observers.append(nc.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak owner] note in
            guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let flags = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                if value == AVAudioSession.InterruptionType.began.rawValue {
                    owner?.suspendPlayback()
                } else if value == AVAudioSession.InterruptionType.ended.rawValue {
                    owner?.resumePlayback(allowed: AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume))
                }
            }
        })
        registrations.observers.append(nc.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
        ) { [weak owner] note in
            let value = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                owner?.engine.updateOutput()
                if value == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    owner?.stopForUser()
                } else { owner?.publish() }
            }
        })
        registrations.observers.append(nc.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak owner] _ in
            MainActor.assumeIsolated { owner?.resetServices() }
        })
    }

    private func bind(_ command: MPRemoteCommand,
                      perform: @escaping @MainActor @Sendable (PlaybackCoordinator, Double?) -> Void) {
        commands.append(command)
        let handler: @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = { [weak self] event in
            let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
            Task { @MainActor in
                guard let owner = self?.owner, owner.current != nil else { return }
                perform(owner, time)
            }
            return .success
        }
        registrations.targets.append((command, command.addTarget(handler: handler)))
    }

    func update(_ player: PlaybackCoordinator) {
        let center = MPNowPlayingInfoCenter.default()
        for command in commands { command.isEnabled = player.current != nil }
        guard let song = player.current else {
            artworkTask?.cancel()
            #if DEBUG
            print("[NowPlaying] clear: empty queue")
            #endif
            center.nowPlayingInfo = nil
            #if DEBUG
            lastFields = nil
            #endif
            artworkID = nil
            artwork = nil
            return
        }
        let key = player.library.artKey(song)
        if artworkID != key {
            artworkTask?.cancel()
            artworkID = key
            let store = player.library.artwork
            apply(store.fallback(key))
            #if DEBUG
            print("[NowPlaying] artwork reset, generated fallback ready")
            #endif
            if key.url != nil {
                artworkTask = Task { [weak self, weak player] in
                    let image = await store.image(key, pixels: 960)
                    guard !Task.isCancelled, let self, let player, self.artworkID == key,
                          let current = player.current, player.library.artKey(current) == key else { return }
                    self.apply(image)
                    #if DEBUG
                    print("[NowPlaying] artwork resolved")
                    #endif
                    self.update(player)
                }
            }
        }
        var fields = MediaSnapshot(title: song.title, artist: song.performer, album: song.record,
                                   duration: song.duration, seconds: player.engine.seconds,
                                   playing: player.engine.status == .playing).fields
        fields[MPMediaItemPropertyArtwork] = artwork
        fields[MPNowPlayingInfoPropertyPlaybackQueueIndex] = player.queue.index
        fields[MPNowPlayingInfoPropertyPlaybackQueueCount] = player.queue.order.count
        center.nowPlayingInfo = fields
        #if DEBUG
        lastFields = fields
        print("[NowPlaying] publish, realArtRequested=\(key.url != nil) playing=\(player.engine.status == .playing)")
        #endif
    }
}
