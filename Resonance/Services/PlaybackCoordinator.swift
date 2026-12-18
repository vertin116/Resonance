import Foundation
import Observation

@MainActor @Observable final class PlaybackCoordinator {
    private(set) var library: LibraryRepository
    func activate(_ restored: LibraryRepository) {
        preparation?.cancel()
        preparation = nil
        library.batch.task?.cancel()
        sleep.cancel()
        engine.clear()
        interruption = ResumePolicy()
        current = nil
        expanded = false
        queue = MusicQueue()
        library = restored
        publish()
        message = "音乐库已恢复 · " + String(restored.tracks.count) + " 首"
    }
    let engine = AudioPlaybackEngine()
    let sleep = SleepTimer()
    private var preparation: Task<Void,Never>?
    private var requestedPlay = false
    @ObservationIgnored private var queueChanged = true
    private(set) var queue = MusicQueue() { didSet { queueChanged = true } }
    private(set) var current: Track?
    var message: String?
    var expanded = false
    func like(_ track: Track) {
        do { try library.favorite(track) }
        catch { message = error.localizedDescription }
    }
    private(set) var controls: SystemPlayback?
    private(set) var interruption = ResumePolicy()

    func installSystemControls() {
        guard controls == nil else { return }
        controls = SystemPlayback(self)
        engine.onStatus = { [weak self] in self?.publish() }
        publish()
    }

    func publish() { controls?.update(self) }

    func suspendPlayback() {
        interruption.begin(wasPlaying: engine.wantsPlayback)
        requestedPlay = false
        engine.pause(interrupted: true)
        save()
    }

    func resumePlayback(allowed: Bool) {
        if interruption.end(allowed: allowed) { engine.play() }
        publish()
    }

    func stopForUser() {
        interruption.cancel()
        requestedPlay = false
        engine.pause()
        save()
    }

    func resetServices() {
        let position = engine.seconds
        interruption = ResumePolicy()
        engine.rebuild()
        if let current { prepare(current,position:position,autoplay:false) }
        publish()
    }

    init(_ library: LibraryRepository) {
        self.library = library
        engine.onDuration = { [weak self] duration in
            guard let self, let song = self.current, abs(song.duration - duration) > 0.05 else { return }
            #if DEBUG
            print("[Playback] item duration corrected, delta > 50 ms")
            #endif
            song.duration = duration
            self.save()
        }
        engine.onEnd = { [weak self] in self?.step(natural: true) }
        engine.onCheckpoint = { [weak self] in self?.save() }
        engine.onStart = { [weak self] in
            guard let self, let current = self.current else { return }
            let limit = UserDefaults.standard.integer(forKey:"pcmLimit")
            if limit > 0 { Task { await StorageStats.trim(self,bytes:Int64(min(limit,4096))*1048576) } }
            self.library.batch.enqueue([current], in: self.library, playback: true)
            do { try self.library.record(current) }
            catch { self.message = error.localizedDescription }
        }
        do {
            let (restored, time) = try library.restore()
            queue = restored
            current = findCurrent()
            // Cold launch never activates the audio session.
            if let current {
                prepare(current,position:min(time,current.duration),autoplay:false)
            }
        } catch { message = error.localizedDescription }
    }

    func play(_ tracks: [Track], at index: Int) {
        guard tracks.indices.contains(index) else { return }
        queue = MusicQueue(tracks.map(\.id), at: index, mode: queue.mode)
        load()
    }

    func enqueue(_ track: Track, next: Bool) {
        queue.enqueue(track.id, next: next)
        if current == nil { load(autoplay: false) }
        else { save() }
    }

    func removeUpcoming(_ offsets: IndexSet) {
        queue.removeUpcoming(offsets)
        save()
    }

    func moveUpcoming(_ offsets: IndexSet, to destination: Int) {
        queue.moveUpcoming(offsets, to: destination)
        save()
    }

    func removeEntries(_ ids:Set<UUID>) {
        let offsets = IndexSet(queue.upcoming.enumerated().compactMap { ids.contains($0.element.id) ? $0.offset : nil })
        if !offsets.isEmpty { removeUpcoming(offsets) }
    }

    func reorder(_ snapshot:[MusicQueue.Entry],from:IndexSet,to:Int) {
        guard snapshot == queue.upcoming else { return }
        moveUpcoming(from,to:to)
    }

    func playList(_ songs: [Track], shuffled: Bool) {
        guard !songs.isEmpty else { return }
        let start = shuffled ? Int.random(in: songs.indices) : 0
        queue = MusicQueue(songs.map(\.id), at: start, mode: shuffled ? .shuffle : .ordered)
        load()
    }

    func select(_ index: Int) {
        queue.select(index)
        load()
    }

    func step(back: Bool = false, natural: Bool = false) {
        if natural, let id = sleep.endTrack, id == current?.id {
            sleep.cancel()
            stopForUser()
            engine.seek(0)
            return
        }
        if queue.advance(back: back, natural: natural) {
            load()
        } else {
            load(autoplay: false)
        }
    }

    func change(_ mode: PlayMode) {
        queue.change(mode)
        save()
    }

    func toggle() {
        if interruption.active { stopForUser(); return }
        if preparation != nil { requestedPlay.toggle(); return }
        if engine.status == .idle, current != nil { load(); return }
        if case .failed = engine.status {
            load()
        } else if engine.wantsPlayback {
            if engine.effects.fadeOut && engine.advancing {
                engine.ramp(to:0,duration:0.3,thenPause:true)
            } else { stopForUser() }
        } else { engine.play() }
    }

    func delete(_ track: Track) {
        let id = track.id
        let active = current?.id == id
        if active {
            engine.clear()
            current = nil
            expanded = false
        }
        do { try library.delete(track) }
        catch { message = error.localizedDescription }
        if !library.tracks.contains(where: { $0.id == id }) {
            queue.prune { $0 != id }
        }
        if active { load(autoplay: false) }
        else { save() }
    }

    func save() {
        publish()
        do {
            try library.checkpoint(queue,seconds:engine.seconds,includeOrder:queueChanged)
            queueChanged = false
        }
        catch { message = error.localizedDescription }
    }

    private func findCurrent() -> Track? {
        library.tracks.first { $0.id == queue.current?.track }
    }

    private func prepare(_ track: Track, position: Double = 0, autoplay: Bool) {
        preparation?.cancel()
        preparation = nil
        let url = library.original(track)
        guard ["Vorbis","Opus"].contains(track.codec ?? ""), library.audio(track) == url else {
            engine.load(library.audio(track),position:position,autoplay:autoplay,original:url)
            return
        }
        engine.clear()
        requestedPlay = autoplay
        let id = track.id
        preparation = Task { [weak self] in
            do {
                try await OggPlayback.regenerate(url)
                guard !Task.isCancelled, let self, self.current?.id == id else { return }
                self.preparation = nil
                self.engine.load(self.library.audio(track),position:position,autoplay:self.requestedPlay && !self.interruption.active,original:url)
                self.publish()
            } catch {
                if !Task.isCancelled {
                    self?.preparation = nil
                    self?.message = error.localizedDescription
                }
            }
        }
    }

    private func load(autoplay: Bool = true) {
        interruption.cancel()
        current = findCurrent()
        if let id = sleep.endTrack, current?.id != id { sleep.cancel() }
        if let current { prepare(current,autoplay:autoplay && !interruption.active) }
        else { preparation?.cancel(); preparation = nil; engine.clear() }
        save()
    }
}
