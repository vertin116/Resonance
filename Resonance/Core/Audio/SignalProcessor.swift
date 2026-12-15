import AVFoundation

final class SignalProcessor {
    private let raw = rs_unit()!
    deinit { rs_release(raw) }
    func gain(_ db: Float) { rs_gain(raw,db) }
    func status(_ field: Int32) -> Float { rs_status(raw,field) }
    func configure(_ effects: Effects,_ tags: GainTags) {
        let p = effects.active && effects.equalize ? effects.eq.parameters : Array(repeating:Float(0),count:40)
        rs_config(raw,p,Float(effects.gain(tags)),effects.active ? Float(effects.balance) : 0,
                  effects.active && effects.mono ? 1 : 0,effects.active && effects.soft ? 1 : 0)
    }
    func capture(_ enabled: Bool) { rs_capture(raw,enabled ? 1 : 0) }
    func waveform() -> [Float] {
        var data = Array(repeating:Float(0),count:2048)
        rs_copy(raw,&data)
        return data
    }
    static func fft(_ samples: [Float]) -> [Float] {
        var bins = Array(repeating:Float(0),count:1024)
        if samples.count == 2048 { rs_fft(samples,&bins) }
        return bins
    }
    #if DEBUG
    func process(_ samples: [Float],rate: Float = 48000) -> [Float] {
        var data = samples
        if !data.isEmpty { rs_offline(raw,&data,Int32(samples.count),rate) }
        return data
    }
    #endif
    func attach(_ item: AVPlayerItem, track: AVAssetTrack) -> Bool {
        rs_attach(raw,item,track) == 1
    }
}
