import AVFoundation

// Keep AVPlayer as the only transport. A derived PCM file is used only if
// the OS cannot decode the stream or reports a conflicting duration.
enum OggPlayback {
    static func cache(_ source: URL) -> URL {
        source.deletingLastPathComponent().appendingPathComponent("playback.caf")
    }

    static func regenerate(_ source: URL) async throws {
        try await prepare(source,info:ContainerTags.read(source))
    }

    static func prepare(_ url: URL, info: ContainerTags) async throws {
        guard let rate = info.rate, let channels = info.channels, let duration = info.duration,
              (8000...192000).contains(rate), (1...2).contains(channels), duration > 0 else {
            throw MusicError.invalid
        }
        let output = cache(url)
        if FileManager.default.fileExists(atPath: output.path),
           let file = try? AVAudioFile(forReading: output),
           file.fileFormat.sampleRate == Double(rate), file.fileFormat.channelCount == AVAudioChannelCount(channels),
           abs(Double(file.length) / file.fileFormat.sampleRate - duration) < 0.05 { return }
        let asset = AudioTags.asset(url)
        if !FileManager.default.fileExists(atPath: output.path),
           let seconds = try? await asset.load(.duration).seconds,
           abs(duration - seconds) < 0.05, (try? await asset.load(.isPlayable)) == true,
           let track = try? await asset.loadTracks(withMediaType: .audio).first,
           (try? AudioTags.probe(asset, track)) != nil { return }

        #if DEBUG
        print("[Playback] preparing local PCM fallback")
        #endif
        guard Double(PackageFiles.available(url.deletingLastPathComponent())) > duration * Double(rate * channels * 2) + 16777216 else {
            throw TransferError.space
        }
        let temporary = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".caf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try render(url, to: temporary, opus: info.codec == "Opus", rate: rate,
                   channels: channels, duration: duration)
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: temporary)
        } else { try FileManager.default.moveItem(at: temporary, to: output) }
    }

    static func render(_ source: URL, to url: URL, opus: Bool,
                               rate: Int, channels: Int, duration: Double) throws {
        guard duration * Double(rate * channels * 2) <= 2_147_483_648,
              let reader = rs_open(source.path, opus ? 1 : 0, Int32(channels), Int32(rate))
        else { throw MusicError.invalid }
        defer { rs_close(reader) }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate),
                                         channels: AVAudioChannelCount(channels), interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
              let data = buffer.int16ChannelData?[0] else { throw MusicError.invalid }
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatInt16, interleaved: true)
        var count: Int64 = 0
        while true {
            try Task.checkCancellation()
            let frames = rs_read(reader, data, 8192)
            if frames == 0 { break }
            guard frames > 0, frames <= 8192 else { throw MusicError.invalid }
            count += Int64(frames)
            guard Double(count) <= (duration + 1) * Double(rate) else { throw MusicError.invalid }
            buffer.frameLength = AVAudioFrameCount(frames)
            try file.write(from: buffer)
        }
        guard count > 0, abs(Double(count) / Double(rate) - duration) < 0.05 else {
            throw MusicError.invalid
        }
    }
}
