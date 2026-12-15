#if DEBUG
import AVFoundation

enum TestTone {
    static func tag(_ url: URL, title: String, artist: String, album: String) throws {
        func le(_ n: Int) -> Data {
            withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) }
        }
        var info = Data("INFO".utf8)
        for (key, text) in [("INAM", title), ("IART", artist), ("IPRD", album)] {
            let value = Data((text + "\0").utf8)
            info.append(Data(key.utf8))
            info.append(le(value.count))
            info.append(value)
            if value.count % 2 != 0 { info.append(0) }
        }
        var wave = try Data(contentsOf: url)
        wave.append(Data("LIST".utf8))
        wave.append(le(info.count))
        wave.append(info)
        wave.replaceSubrange(4..<8, with: le(wave.count - 8))
        try wave.write(to: url)
    }

    static func write(_ url: URL, seconds: Int = 6, frequency: Double = 440) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 44100.0, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let count: AVAudioFrameCount = 44100
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count),
              let samples = buffer.floatChannelData?[0] else { throw MusicError.invalid }
        buffer.frameLength = count
        for i in 0..<Int(count) {
            samples[i] = Float(sin(Double(i) * frequency * 2 * .pi / 44100)) * 0.02
        }
        if ProcessInfo.processInfo.arguments.contains("--sound-demo") && frequency == 220 {
            for i in 0..<Int(count) {
                let t = Double(i)/44100
                var value = 0.0
                for (j,hz) in [55,110,220,330,440,554,660,880,1320,1760,3520,7040].enumerated() {
                    let envelope = 0.6 + 0.4*cos(2*Double.pi*t*Double(1+j%4))
                    value += sin(2*Double.pi*t*Double(hz))*envelope*(j == 2 ? 0.12 : 0.04)
                }
                samples[i] = Float(value)
            }
        }
        for _ in 0..<seconds { try file.write(from: buffer) }
    }
}
#endif
