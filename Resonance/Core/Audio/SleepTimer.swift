import Foundation
import Observation

@Observable @MainActor final class SleepTimer {
    private(set) var deadline: ContinuousClock.Instant?
    private(set) var endTrack: UUID?
    private weak var fading: AudioPlaybackEngine?
    private var task: Task<Void,Never>?
    var remaining: Int {
        guard let deadline else { return 0 }
        return max(0,Int(ContinuousClock.now.duration(to:deadline).components.seconds))
    }
    func cancel() {
        task?.cancel()
        fading?.restoreVolume()
        fading = nil
        task = nil
        endTrack = nil
        deadline = nil
    }
    func afterTrack(_ song: UUID) { cancel(); endTrack = song }
    func schedule(seconds: Int, player: PlaybackCoordinator, fade: Bool) {
        cancel()
        let end = ContinuousClock.now.advanced(by:.seconds(max(1,min(seconds,86400))))
        deadline = end
        task = Task { [weak self, weak player] in
            do {
                if fade {
                    try await Task.sleep(until:end.advanced(by:.seconds(-5)),clock:.continuous)
                    if let engine = player?.engine, engine.wantsPlayback { self?.fading = engine; engine.ramp(to:0,duration:5) }
                }
                try await Task.sleep(until:end,clock:.continuous)
                guard !Task.isCancelled else { return }
                player?.stopForUser()
                self?.cancel()
            } catch {}
        }
    }
}
