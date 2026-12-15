import SwiftUI

struct SpectrumPage: View {
    let engine: AudioPlaybackEngine
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var accent = Color.teal
    @State private var mode = 0
    @State private var values = Array(repeating:0.0,count:48)
    @State private var wave = [Float]()
    @State private var peak = 0.0
    private var enabled: Bool { phase == .active && engine.effects.active && engine.advancing }
    private let styles = ["柱状","曲线","镜像","波形","电平"]

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                if let track = player.current {
                    HStack {
                        Cover(track:track,size:54)
                        VStack(alignment:.leading) {
                            Text(track.title).font(.headline)
                            Text(track.performer).foregroundStyle(.secondary)
                        }
                    }
                    .task(id:player.library.artKey(track)) {
                        if let url = player.library.artKey(track).url {
                            let rgb = await Task.detached { Backdrop.dominant(url) }.value
                            if !Task.isCancelled { accent = Color(red:rgb[0],green:rgb[1],blue:rgb[2]) }
                        } else { accent = .teal }
                    }
                }
                Picker("显示",selection:$mode) {
                    ForEach(styles.indices,id:\.self) { i in Text(styles[i]).tag(i) }
                }.pickerStyle(.segmented)
                VStack(alignment:.leading) {
                    Text(enabled && peak>0 ? String(format:"峰值频率 %.0f Hz",peak) : engine.signalState)
                        .font(.caption.monospacedDigit())
                    if mode == 4 {
                        meters.frame(height:215)
                    } else {
                        SignalPlot(mode:mode,values:values,wave:wave,tint:accent).frame(height:215)
                        HStack { Text(mode == 3 ? "最近 2048 帧" : "低频"); Spacer(); Text(mode == 3 ? "时间 →" : "高频") }.font(.caption2)
                    }
                }.padding(20).background(Color.black.opacity(0.86),in:RoundedRectangle(cornerRadius:24)).foregroundStyle(.white)
                if mode != 4 { meters }
                Text(engine.effects.active ? "处理后 PCM · Hann 窗 · 2048 点 FFT · 48 个对数频带。立体声频谱取左右平均，反相内容可能相消。" : "请先在音效中心打开总开关，再播放本地音乐。")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding()
        }.navigationTitle("实时分析")
        .task(id:enabled) {
            guard enabled else { values = Array(repeating:0,count:48); wave = []; peak = 0; return }
            var last: SignalProcessor?
            defer { last?.capture(false) }
            while !Task.isCancelled {
                if last !== engine.processor {
                    last?.capture(false)
                    last = engine.processor
                    last?.capture(true)
                }
                if let unit = last, unit.status(0)>0 {
                    let rate = Double(unit.status(0))
                    let samples = unit.waveform()
                    wave = samples
                    let bins = SignalProcessor.fft(samples)
                    let i = bins.indices.dropFirst().max { bins[$0] < bins[$1] } ?? 0
                    peak = bins[i] > 0.0001 ? Double(i)*rate/2048 : 0
                    var next = Array(repeating:0.0,count:48)
                    for j in 1..<bins.count {
                        let hz = Double(j)*rate/2048
                        if hz < 20 || hz > 20000 { continue }
                        let k = min(47,Int(log(hz/20)/log(min(20000,rate/2)/20)*48))
                        let db = 20*log10(max(1e-6,Double(bins[j])))
                        next[k] = max(next[k],min(1,(db+84)/84))
                    }
                    values = zip(next,values).map { max($0.0,$0.1*0.78) }
                }
                try? await Task.sleep(for:.milliseconds(reduced ? 300 : 50))
            }
        }
    }

    private var meters: some View {
        TimelineView(.animation(minimumInterval:reduced ? 0.3 : 0.1,paused:!enabled)) { _ in
            VStack(alignment:.leading,spacing:16) {
                let channels = engine.processor?.status(4) == 2 ? 2 : 1
                ForEach(0..<channels,id:\.self) { i in
                    let peak = enabled ? engine.processor?.status(Int32(i+5)) ?? 0 : 0
                    let rms = enabled ? engine.processor?.status(Int32(i+7)) ?? 0 : 0
                    Text((channels == 1 ? "M" : i == 0 ? "L" : "R") + "  Peak " + level(peak) + "   RMS " + level(rms))
                        .font(.caption.monospacedDigit())
                    ProgressView(value:max(0,min(1,(20*log10(max(1e-6,Double(peak)))+72)/72))).tint(peak>1 ? .orange : .teal)
                }
            }
        }
    }
}

private struct SignalPlot: View {
    let mode: Int
    let values: [Double]
    let wave: [Float]
    let tint: Color
    var body: some View {
        Canvas { context,size in
            let width = size.width, h = size.height
            let ink = GraphicsContext.Shading.linearGradient(Gradient(colors:[.mint,.cyan,tint,.white]),startPoint:.zero,endPoint:CGPoint(x:width,y:h))
            if mode == 3 {
                var path = Path()
                for i in wave.indices {
                    let pt = CGPoint(x:width*Double(i)/Double(wave.count),y:h*0.5-Double(wave[i])*h*0.48)
                    if i == 0 { path.move(to:pt) } else { path.addLine(to:pt) }
                }
                context.stroke(path,with:ink,lineWidth:1.3)
            } else {
                let w = width/Double(values.count)
                var curve = Path()
                for i in values.indices {
                    let x = w*Double(i),height = h*values[i]
                    if mode == 1 {
                        let point = CGPoint(x:x+w*0.5,y:h-height)
                        if i == 0 { curve.move(to:point) }
                        else { curve.addCurve(to:point,control1:CGPoint(x:x,y:h-h*values[i-1]),control2:CGPoint(x:x,y:point.y)) }
                    } else if height>0 {
                        let box = CGRect(x:x,y:mode == 2 ? (h-height)/2 : h-height,width:w*0.72,height:height)
                        context.fill(Path(roundedRect:box,cornerRadius:2),with:ink)
                    }
                }
                if mode == 1 { context.stroke(curve,with:ink,lineWidth:2) }
            }
        }.clipped()
    }
}
