import AVFoundation
import Observation

@MainActor @Observable final class AudioPlaybackEngine {
    enum Status: Equatable { case idle, loading, playing, paused, failed(String) }
    private var player = AVPlayer()
    var mediaTime: Double {
        guard status != .paused, seekID == nil, player.currentItem != nil else { return seconds }
        let actual = player.currentTime().seconds
        return actual.isFinite ? max(0, actual) : seconds
    }
    var seeking: Bool { seekID != nil }
    var advancing: Bool { !seeking && wantsPlayback && status == .playing && player.timeControlStatus == .playing }
    private(set) var jump = UUID()
    private(set) var outputID = ""
    private(set) var port = ""
    private(set) var deviceAdvance = 0.0
    var latency: Double { AVAudioSession.sharedInstance().outputLatency }
    var rate: Float { player.rate }
    func updateOutput() {
        let out = AVAudioSession.sharedInstance().currentRoute.outputs.first
        selectOutput(out?.uid ?? "",type:out?.portType.rawValue ?? "—")
    }
    func selectOutput(_ id: String,type: String) {
        outputID = id
        port = type
        deviceAdvance = outputID.isEmpty ? 0 : UserDefaults.standard.double(forKey:"sync.route."+outputID)
        if !(-2...2).contains(deviceAdvance) { deviceAdvance = 0 }
    }
    func setAdvance(_ value: Double) {
        guard !outputID.isEmpty, (-2...2).contains(value) else { return }
        UserDefaults.standard.set(value,forKey:"sync.route."+outputID)
        deviceAdvance = value
    }
    #if DEBUG
    private var lateness = [Double]()
    private(set) var transitionReport = "等待行边界"
    private var measuring = false
    private var cpu = 0.0
    private var startMeasure = 0.0
    private func usage() -> (Double,Int) {
        var value = rusage()
        getrusage(RUSAGE_SELF,&value)
        let seconds = Double(value.ru_utime.tv_sec) + Double(value.ru_stime.tv_sec)
        let micros = Double(value.ru_utime.tv_usec) + Double(value.ru_stime.tv_usec)
        return (seconds + micros/1000000,Int(value.ru_maxrss))
    }
    func beginMeasurement() {
        lateness = []
        cpu = usage().0
        startMeasure = ProcessInfo.processInfo.systemUptime
        measuring = true
    }
    func noteTransition(_ ms: Double) {
        guard measuring else { return }
        lateness.append(ms)
        let data = lateness.sorted()
        let count = Double(data.count)
        transitionReport = String(format:"n %d mean %.2f max %.2f p95 %.2f ms",data.count,
            data.reduce(0,+)/count,data.last ?? 0,data[Int(ceil(count*0.95))-1])
        let stats = usage()
        let elapsed = ProcessInfo.processInfo.systemUptime-startMeasure
        transitionReport += String(format:" · %.1fs CPU %.1f%% RSS %ld",elapsed,(stats.0-cpu)*100/max(elapsed,0.001),stats.1)
    }
    #endif
    private var fade: Task<Void,Never>?
    func ramp(to target: Float,duration: Double,thenPause: Bool = false) {
        fade?.cancel()
        let initial = player.volume
        fade = Task { [weak self] in
            let steps = max(1,Int(duration*50))
            for i in 1...steps {
                try? await Task.sleep(for:.milliseconds(20))
                guard !Task.isCancelled else { return }
                self?.player.volume = initial+(target-initial)*Float(i)/Float(steps)
            }
            if thenPause { self?.pause(); self?.onCheckpoint?() }
        }
    }
    func restoreVolume() { fade?.cancel(); player.volume = 1 }
    private var sessionActive = false
    var onStatus: (() -> Void)?
    var onDuration: ((Double) -> Void)?
    private var reportedDuration = 0.0
    private var observation: ObservationLease?
    private var generation = UUID()
    private var seekID: UUID?
    private(set) var status: Status = .idle {
        didSet { if oldValue != status { onStatus?() } }
    }
    private(set) var seconds = 0.0
    private(set) var wantsPlayback = false
    var onEnd: (() -> Void)?
    var onStart: (() -> Void)?
    var onCheckpoint: (() -> Void)?
    private var lastSave = 0.0
    private var recorded = false

    var effects = Effects.read() {
        didSet {
            effects.save()
            if let processor { processor.configure(effects,tags) }
            else if effects.active, let item = player.currentItem, installing == nil { attach(item) }
        }
    }
    private(set) var processor: SignalProcessor?
    private(set) var tags = GainTags()
    private(set) var signalNote = ""
    private var originalURL: URL?
    private var installing: Task<Void,Never>?
    private var pendingPosition = 0.0
    private var waitingForMix = false
    var processingRate: Double { Double(processor?.status(0) ?? 0) }
    var signalState: String {
        if !effects.active { return "旁路" }
        if !signalNote.isEmpty { return signalNote }
        if processingRate < 0 { return "不支持此 PCM 格式，已旁路" }
        if processingRate == 0 || (processor?.status(3) ?? 0) == 0 { return "等待 PCM 信号" }
        return "处理链已接入"
    }

    private func attach(_ item: AVPlayerItem) {
        guard let originalURL else { return }
        let token = generation
        installing = Task { [weak self] in
            let info = await Task.detached(priority:.utility) { LoudnessResult.read(originalURL) }.value
            let tracks = try? await item.asset.loadTracks(withMediaType:.audio)
            guard let self,self.generation == token,!Task.isCancelled else { return }
            self.installing = nil
            self.tags = info
            if self.effects.active {
                let unit = SignalProcessor()
                unit.configure(self.effects,info)
                if let track = tracks?.first, tracks?.count == 1, unit.attach(item,track:track) {
                    self.processor = unit
                    self.signalNote = ""
                } else { self.signalNote = "无法接入，已旁路" }
            }
            if self.waitingForMix {
                self.waitingForMix = false
                self.install(item,position:self.pendingPosition,autoplay:self.wantsPlayback)
            }
        }
    }

    func scanned(_ result: LoudnessResult,source: URL) {
        guard originalURL == source else { return }
        tags.measured = result.lufs
        if tags.peak == nil { tags.peak = result.peak }
        processor?.configure(effects,tags)
    }

    func load(_ url: URL, position: Double = 0, autoplay: Bool, original: URL? = nil) {
        clear(keepSession: autoplay)
        guard FileManager.default.fileExists(atPath: url.path) else {
            fail(MusicError.missing.localizedDescription)
            return
        }
        originalURL = original ?? url
        let item = AVPlayerItem(asset:AudioTags.asset(url))
        if effects.active {
            waitingForMix = true
            pendingPosition = position
            wantsPlayback = autoplay
            status = .loading
            attach(item)
        } else { install(item,position:position,autoplay:autoplay) }
    }

    private func install(_ item: AVPlayerItem,position: Double,autoplay: Bool) {
        let token = generation
        let lease = ObservationLease()
        observation = lease
        for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            let ended = name == AVPlayerItem.didPlayToEndTimeNotification
            lease.tokens.append(NotificationCenter.default.addObserver(
                forName: name, object: item, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    if ended {
                        self.wantsPlayback = false
                        self.status = .paused
                        self.onEnd?()
                    } else {
                        self.fail(self.player.currentItem?.error?.localizedDescription ?? "播放意外中断")
                    }
                }
            })
        }
        lease.control = player.observe(\.timeControlStatus,options:[.new]) { [weak self] _,_ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if self.wantsPlayback { self.sample() }
            }
        }
        player.replaceCurrentItem(with: item)
        status = .paused
        if position > 0 { seek(position) }
        if autoplay { play() }
        lease.task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard self?.generation == token else { return }
                let active = self?.wantsPlayback == true
                if active || self?.seekID != nil { self?.sample() }
                try? await Task.sleep(for: .milliseconds(active ? 200 : 500))
            }
        }
    }

    func play() {
        if waitingForMix { wantsPlayback = true; return }
        guard player.currentItem != nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            if !sessionActive {
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                sessionActive = true
            }
            player.allowsExternalPlayback = true
            wantsPlayback = true
            status = .loading
            updateOutput()
            restoreVolume()
            if effects.fadeIn { player.volume = 0; ramp(to:1,duration:0.35) }
            player.play()
        } catch { fail(error.localizedDescription) }
    }

    func pause(interrupted: Bool = false) {
        wantsPlayback = false
        player.pause()
        restoreVolume()
        if interrupted { sessionActive = false }
        else { deactivate() }
        sample()
        if case .failed = status { return }
        status = .paused
    }

    func seek(_ time: Double) {
        guard time.isFinite else { return }
        if waitingForMix { pendingPosition = max(0,time); return }
        guard player.currentItem != nil else { return }
        restoreVolume()
        let token = UUID()
        seconds = mediaTime
        seekID = token
        player.currentItem?.cancelPendingSeeks()
        let target = CMTime(seconds: max(0, time), preferredTimescale: 60000)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekID == token else { return }
                self.seekID = nil
                self.jump = UUID()
                self.sample()
                self.onCheckpoint?()
            }
        }
    }

    func rebuild() {
        sessionActive = false
        clear()
        player = AVPlayer()
    }

    private func deactivate() {
        guard sessionActive else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            // A system interruption may already have deactivated the session.
        }
        sessionActive = false
    }

    func clear(keepSession: Bool = false) {
        restoreVolume()
        installing?.cancel()
        installing = nil
        waitingForMix = false
        processor = nil
        originalURL = nil
        tags = GainTags()
        signalNote = ""
        generation = UUID()
        reportedDuration = 0
        seekID = nil
        observation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        if !keepSession { deactivate() }
        status = .idle
        recorded = false
        wantsPlayback = false
        seconds = 0
        lastSave = 0
    }

    private func sample() {
        guard let item = player.currentItem else { return }
        if case .failed = status { return }
        if item.status == .failed {
            fail(item.error?.localizedDescription ?? MusicError.invalid.localizedDescription)
            return
        }
        let duration = item.duration.seconds
        if duration.isFinite, duration > 0, abs(duration - reportedDuration) > 0.001 {
            reportedDuration = duration
            onDuration?(duration)
        }
        let value = player.currentTime().seconds
        if seekID == nil, value.isFinite, value >= 0, seconds != value { seconds = value }
        if seeking { return }
        if wantsPlayback && player.timeControlStatus == .playing {
            if status != .playing { status = .playing }
            if !recorded {
                recorded = true
                onStart?()
            }
        } else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate && wantsPlayback {
            if status != .loading { status = .loading }
        } else if status == .playing {
            wantsPlayback = false
            status = .paused
        }
        if abs(seconds - lastSave) >= 5 {
            lastSave = seconds
            onCheckpoint?()
        }
    }

    private func fail(_ message: String) {
        player.pause()
        deactivate()
        wantsPlayback = false
        status = .failed(message)
    }
}

private final class ObservationLease {
    var control: NSKeyValueObservation?
    var tokens: [NSObjectProtocol] = []
    var task: Task<Void, Never>?
    deinit {
        task?.cancel()
        for token in tokens { NotificationCenter.default.removeObserver(token) }
    }
}
