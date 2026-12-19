import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

private func dbText(_ x: Double) -> String { String(format:"%+.1f dB",x) }
func level(_ x: Float) -> String { x > 0 ? String(format:"%.1f dBFS",20*log10(x)) : "−∞" }
private func gainText(_ x: Double?) -> String { x.map(dbText) ?? "无" }

struct SoundCenter: View {
    @Environment(PlaybackCoordinator.self) private var player
    private var engine: AudioPlaybackEngine { player.engine }
    var body: some View {
        @Bindable var audio = engine
        List {
            Section {
                Toggle("音效总开关",isOn:$audio.effects.active).accessibilityIdentifier("dsp-master")
                SignalBadge(engine:engine)
                NavigationLink { SpectrumPage(engine:engine) } label: {
                    Label("实时分析",systemImage:"waveform.path.ecg")
                }.accessibilityIdentifier("spectrum")
            } footer: {
                Text("关闭后旁路均衡、响度与声道处理。音效在本地单轨浮点 PCM 上生效，外部设备最终输出未知。")
            }
            Section("调音与响度") {
                NavigationLink { EqualizerPage(engine:engine) } label: {
                    Label("均衡器与前级",systemImage:"slider.vertical.3")
                }.accessibilityIdentifier("equalizer")
                NavigationLink { PresetsPage(engine:engine) } label: { Label("均衡器预设",systemImage:"slider.horizontal.3") }.accessibilityIdentifier("presets")
                NavigationLink { GainPage(engine:engine) } label: { Label("ReplayGain 与响度扫描",systemImage:"waveform.badge.magnifyingglass") }.accessibilityIdentifier("loudness")
            }
            Section("播放") {
                NavigationLink { SignalChain(engine:engine) } label: { Label("音频信号链与输出",systemImage:"cable.connector") }.accessibilityIdentifier("signal-chain")
                NavigationLink { TransitionPage(engine:engine) } label: { Label("声道与播放过渡",systemImage:"speaker.wave.2") }.accessibilityIdentifier("transitions")
                NavigationLink { TimerPage() } label: { Label("睡眠定时器",systemImage:"moon.zzz") }.accessibilityIdentifier("sleep")
            }
        }.navigationTitle("音效中心")
    }
}

private struct SignalBadge: View {
    @Environment(\.scenePhase) private var phase
    let engine: AudioPlaybackEngine
    var body: some View {
        TimelineView(.animation(minimumInterval:0.25,paused:phase != .active || !engine.advancing)) { _ in
            VStack(alignment:.leading,spacing:8) {
                Label(engine.signalState,systemImage:"waveform").font(.headline)
                if let unit = engine.processor, engine.effects.active, unit.status(0)>0 {
                    let peak = engine.advancing ? unit.status(2) : 0
                    ProgressView(value:min(1,Double(peak))).tint(peak >= 1 ? .red : .teal)
                    HStack {
                        Text("峰值 " + level(peak))
                        Spacer()
                        Text("\(Int(unit.status(0))) Hz")
                    }.font(.caption.monospacedDigit())
                    if unit.status(10)>0 {
                        Text("本曲处理信号曾超过 0 dBFS（保护前）").font(.caption).foregroundStyle(.orange)
                    }
                }
            }.padding(.vertical,6)
        }
    }
}

private struct ResponseGraph: View {
    let eq: Equalizer
    let rate: Double
    var body: some View {
        let values = eq.curve(rate)
        Canvas { context,size in
            let upper = max(21,min(20000,rate*0.4998))
            for frequency in [100.0,1000,10000] where frequency < upper {
                let x = log(frequency/20)/log(upper/20)*size.width
                var guide = Path()
                guide.move(to:CGPoint(x:x,y:0))
                guide.addLine(to:CGPoint(x:x,y:size.height))
                context.stroke(guide,with:.color(.secondary.opacity(0.16)),lineWidth:1)
            }
            for y in [0.125,0.5,0.875] {
                var grid = Path()
                grid.move(to:CGPoint(x:0,y:y*size.height))
                grid.addLine(to:CGPoint(x:size.width,y:y*size.height))
                context.stroke(grid,with:.color(.secondary.opacity(0.26)),lineWidth:1)
            }
            var line = Path()
            for (i,value) in values.enumerated() {
                let x = Double(i)/Double(values.count-1)*size.width
                let y = min(1,max(0,0.5-value/32))*size.height
                if i == 0 { line.move(to:CGPoint(x:x,y:y)) }
                else { line.addLine(to:CGPoint(x:x,y:y)) }
            }
            var fill = line
            fill.addLine(to:CGPoint(x:size.width,y:size.height/2))
            fill.addLine(to:CGPoint(x:0,y:size.height/2))
            fill.closeSubpath()
            context.fill(fill,with:.color(.teal.opacity(0.14)))
            context.stroke(line,with:.linearGradient(Gradient(colors:[.teal,.blue,.indigo]),startPoint:.zero,endPoint:CGPoint(x:size.width,y:0)),lineWidth:3)
        }.frame(height:114).accessibilityLabel("均衡频响预览，正负 16 分贝")
            .accessibilityValue("最低 " + dbText(values.min() ?? 0) + "，最高 " + dbText(values.max() ?? 0))
        HStack { Text("20 Hz"); Spacer(); Text("0 dB 中线"); Spacer(); Text("\(Int(min(20000,rate*0.4998))) Hz") }
            .font(.caption2).foregroundStyle(.secondary)
    }
}

private struct EqualizerPage: View {
    @Bindable var engine: AudioPlaybackEngine
    @Environment(PlaybackCoordinator.self) private var player
    var body: some View {
        let rate = engine.processingRate > 0 ? engine.processingRate : (player.current?.sampleRate ?? 48000)
        let ceiling = min(20000,max(21,rate/2-1))
        Form {
            Section {
                Toggle("启用均衡器",isOn:$engine.effects.equalize).accessibilityIdentifier("eq-enable")
                Picker("模式",selection:$engine.effects.eq.parametric) {
                    Text("10 段").tag(false)
                    Text("参数 EQ").tag(true)
                }.pickerStyle(.segmented)
                ResponseGraph(eq:engine.effects.eq,rate:rate)
                if !engine.effects.active { Text("总开关已关闭 · 仅预览") }
                else { SignalBadge(engine:engine) }
            } footer: { Text("曲线仅表示均衡器设计值。超出当前采样率一半的频段将旁路。无信号时以源采样率或 48 kHz 预览。") }
            if engine.effects.eq.parametric {
                Section("滤波器") {
                    ForEach($engine.effects.eq.bands) { $band in
                        BandPanel(band:$band,ceiling:ceiling)
                    }.onDelete { engine.effects.eq.bands.remove(atOffsets:$0) }
                    Button("添加滤波器") { engine.effects.eq.bands.append(Band(frequency:min(1000,ceiling))) }
                        .disabled(engine.effects.eq.bands.count>=10)
                }
            } else {
                Section("频段 · ±12 dB") {
                    ForEach(Equalizer.centers.indices,id:\.self) { i in
                        let hz = Equalizer.centers[i]
                        HStack {
                            Text(hz<1000 ? "\(hz)" : "\(hz/1000)k").frame(width:46,alignment:.leading)
                            Slider(value:$engine.effects.eq.gains[i],in:-12...12,step:0.5)
                                .accessibilityLabel("\(hz) Hz").accessibilityValue(dbText(engine.effects.eq.gains[i]))
                            Text(String(format:"%+.1f",engine.effects.eq.gains[i])).frame(width:48)
                        }.font(.callout.monospacedDigit()).disabled(Double(hz)>ceiling)
                    }
                }
            }
            Section {
                Text("前级  " + dbText(engine.effects.eq.preamp))
                Slider(value:$engine.effects.eq.preamp,in:-24...6,step:0.5).accessibilityLabel("前级")
                let rg = engine.tags.correction(engine.effects.mode,trim:engine.effects.trim,protect:engine.effects.prevent)
                let peak = max(1,engine.tags.peak ?? 1)
                let boost = engine.effects.equalize ? engine.effects.eq.headroom(rate) : 0
                let suggestion = min(0,-boost-rg-20*log10(peak)-1)
                Button("采用建议前级  " + dbText(suggestion)) { engine.effects.eq.preamp = suggestion }.disabled(suggestion < -24)
                if suggestion < -24 { Text("所需余量超出范围，请降低滤波器增益。") }
                Toggle("软削波保护",isOn:$engine.effects.soft)
                Button("恢复平直") { engine.effects.eq = Equalizer() }
            } header: { Text("余量") } footer: {
                Text("建议按组合频响、响度增益和至少满幅的输入预留 1 dB。瞬态仍可能越界。可选软保护在 0.88 以上平滑饱和，会改变动态，无法预测外部设备真峰值。")
            }
        }.navigationTitle("均衡器").navigationBarTitleDisplayMode(.inline)
    }
}

private struct BandPanel: View {
    @Binding var band: Band
    let ceiling: Double
    var body: some View {
        VStack(alignment:.leading) {
            Toggle("启用",isOn:$band.enabled)
            Picker("类型",selection:$band.kind) {
                ForEach(FilterKind.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            Text("\(Int(band.frequency)) Hz" + (band.frequency>ceiling ? " · 已超限，旁路" : ""))
            Slider(value:Binding(get:{ log10(min(ceiling,band.frequency)) },set:{ band.frequency = min(ceiling,max(20,pow(10,$0).rounded())) }),in:log10(20.0)...log10(ceiling)).accessibilityLabel("频率")
            if band.kind != .lp && band.kind != .hp {
                Text("增益 " + dbText(band.gain))
                Slider(value:$band.gain,in:-12...12,step:0.1).accessibilityLabel("增益")
            }
            Text(String(format:"Q %.2f",band.q))
            Slider(value:$band.q,in:0.2...10,step:0.05).accessibilityLabel("Q")
        }.font(.callout.monospacedDigit())
    }
}

private struct PresetsPage: View {
    @Bindable var engine: AudioPlaybackEngine
    @AppStorage("audio.presets") private var bytes = Data()
    @SceneStorage("presetDraftName") private var name = ""
    @SceneStorage("presetDraftID") private var draftID = ""
    private var rename: UUID? {
        get { UUID(uuidString:draftID) }
        nonmutating set { draftID = newValue?.uuidString ?? "" }
    }
    @State private var importing = false
    @State private var exporting = false
    @State private var message = ""
    @State private var output = LyricExport("")
    private var saved: [SoundPreset] {
        ((try? JSONDecoder().decode([SoundPreset].self,from:bytes)) ?? []).filter { $0.eq.valid }
    }
    func store(_ list: [SoundPreset]) {
        if let data = try? JSONEncoder().encode(list),data.count < 500000 { bytes = data }
        else { message = "预设空间不足" }
    }
    func apply(_ item: SoundPreset) {
        var effects = engine.effects
        effects.eq = item.eq
        effects.equalize = true
        engine.effects = effects
        message = "已载入 " + item.name + (effects.active ? "" : " · 总开关已关")
    }
    var body: some View {
        List {
            Section {
                TextField("预设名称",text:$name)
                Button(rename == nil ? "将当前配置另存为" : "确认重命名") {
                    var list = saved
                    if let i = list.firstIndex(where:{ $0.id == rename }) { list[i].name = name }
                    else { list.append(SoundPreset(name:name,eq:engine.effects.eq)) }
                    store(list)
                    name = ""; rename = nil
                }.disabled(name.isEmpty || name.count>60)
                Button("导入 JSON 预设") { importing = true }
                Button("导出当前配置") {
                    let item = SoundPreset(name:name.isEmpty ? "Custom" : String(name.prefix(60)),eq:engine.effects.eq)
                    if let data = try? JSONEncoder().encode(item) {
                        output = LyricExport(String(decoding:data,as:UTF8.self)); exporting = true
                    }
                }
                if !message.isEmpty { Text(message).font(.footnote) }
            }
            if !saved.isEmpty {
                Section("我的预设") {
                    ForEach(saved) { item in
                        Button(item.name) { apply(item) }.swipeActions {
                            Button("删除",role:.destructive) { store(saved.filter { $0.id != item.id }) }
                            Button("改名") { name = item.name; rename = item.id }
                        }
                    }
                }
            }
            Section("内置 · 选择后可编辑另存") {
                ForEach(SoundPreset.stock) { item in
                    Button(item.name) { apply(item) }.accessibilityIdentifier("preset-"+item.name)
                }
            }
        }.navigationTitle("均衡器预设")
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<32768 else { throw MusicError.invalid }
                var item = try JSONDecoder().decode(SoundPreset.self,from:Data(contentsOf:url))
                guard item.eq.valid,!item.name.isEmpty,item.name.count<=60 else { throw MusicError.invalid }
                item.id = UUID()
                store(saved+[item])
                message = "已导入，点选后应用"
            } catch { message = "无法导入，请检查预设格式和范围。" }
        }
        .fileExporter(isPresented:$exporting,document:output,contentType:.json,defaultFilename:"Resonance.json") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
    }
}

struct GainDetails: View {
    let tags: GainTags
    var body: some View {
        LabeledContent("容器标识",value:tags.container)
        LabeledContent("单曲增益",value:gainText(tags.track))
        LabeledContent("专辑增益",value:gainText(tags.album))
        LabeledContent("单曲峰值",value:tags.peak.map { level(Float($0)) } ?? "无")
        LabeledContent("专辑峰值",value:tags.albumPeak.map { level(Float($0)) } ?? "无")
        LabeledContent("本地扫描",value:tags.measured.map { String(format:"%.2f LUFS",$0) } ?? "未扫描")
    }
}

private struct GainPage: View {
    @Bindable var engine: AudioPlaybackEngine
    @Environment(PlaybackCoordinator.self) private var player
    @State private var job: Task<Void,Never>?
    @State private var progress = 0.0
    @State private var message = ""
    @State private var current = GainTags()
    private func scan(_ songs:[Track]) {
        guard job == nil else { return }
        let library = player.library
        let urls = songs.map { (library.original($0),library.audio($0)) }
        progress = 0
        job = Task {
            defer { job = nil }
            var failed = 0
            for (i,pair) in urls.enumerated() {
                if Task.isCancelled { break }
                do {
                    let info = try await LoudnessResult.scan(pair.1)
                    engine.scanned(info,source:pair.0)
                    if let track = player.current, library.original(track) == pair.0 {
                        current = await Task.detached { LoudnessResult.read(pair.0) }.value
                    }
                } catch { if !Task.isCancelled { failed += 1 } }
                progress = Double(i+1)/Double(urls.count)
                message = "已处理 \(i+1)/\(urls.count) · 失败 \(failed)"
            }
            if Task.isCancelled { message = "扫描已取消" }
        }
    }
    var body: some View {
        Form {
            Section {
                Picker("模式",selection:$engine.effects.mode) {
                    ForEach(GainMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Text("响度前级  " + dbText(engine.effects.trim))
                Slider(value:$engine.effects.trim,in:-12...12,step:0.5).accessibilityLabel("响度前级")
                Toggle("根据峰值限制增益",isOn:$engine.effects.prevent)
                SignalBadge(engine:engine)
            } footer: { Text("专辑标签缺失时使用单曲值，再尝试本机扫描，均缺失时不作调整。目标 −18 LUFS，最多提升 18 dB。峰值限制作用于响度级，不包含后续均衡器提升。") }
            Section {
                if job != nil {
                    ProgressView(value:progress)
                    Button("取消扫描") { job?.cancel() }
                } else {
                    if let song = player.current { Button("扫描当前歌曲") { scan([song]) }.accessibilityIdentifier("scan-gain") }
                    Button("扫描音乐库") { scan(player.library.tracks) }.disabled(player.library.tracks.isEmpty)
                }
                if !message.isEmpty { Text(message).accessibilityIdentifier("gain-scan-result") }
            } footer: { Text("离开页面停止。逐首分析本机可解码的单声道和立体声，保存独立结果，不改写标签。静音、过短、超过六小时或缺少解码缓存时可能失败。") }
            Section("当前歌曲") { GainDetails(tags:current) }
        }.navigationTitle("ReplayGain")
        .onDisappear { job?.cancel() }
        .task(id:player.current?.id) {
            if let song = player.current {
                let url = player.library.original(song)
                let value = await Task.detached { LoudnessResult.read(url) }.value
                if !Task.isCancelled { current = value }
            }
        }
    }
}

struct SignalChain: View {
    let engine: AudioPlaybackEngine
    @Environment(PlaybackCoordinator.self) private var player
    var body: some View {
        List {
            if let song = player.current {
                Section("01 · 源文件") {
                    Text(song.title).font(.headline)
                    LabeledContent("编码",value:song.codec ?? "未知")
                    LabeledContent("源采样率",value:song.sampleRate.map { "\(Int($0)) Hz" } ?? "未知")
                    LabeledContent("解码",value:player.library.audio(song) == player.library.original(song) ? "系统" : "Xiph → PCM 缓存")
                    LabeledContent("播放",value:"AVPlayer")
                }
            }
            Section("02 · 处理链") {
                SignalBadge(engine:engine)
                TimelineView(.periodic(from:.now,by:0.5)) { _ in
                    if engine.effects.active,engine.processingRate>0,let dsp = engine.processor,dsp.status(3)>0 {
                        VStack(spacing:10) {
                            LabeledContent("Tap",value:"Float32 · \(Int(dsp.status(0))) Hz · \(Int(dsp.status(4))) ch")
                            let config = engine.effects
                            let gain = engine.tags.correction(config.mode,trim:config.trim,protect:config.prevent)
                            LabeledContent("ReplayGain · "+config.mode.rawValue,value:dbText(gain))
                            LabeledContent("前级",value:dbText(config.eq.preamp))
                            LabeledContent("合计目标",value:dbText(Double(dsp.status(11))))
                            LabeledContent("均衡",value:config.equalize ? (config.eq.parametric ? "PEQ" : "10 段") : "旁路")
                            LabeledContent("软保护",value:config.soft ? "启用" : "关闭")
                            if dsp.status(4)==2 {
                                LabeledContent("混音",value:config.mono ? "单声道" : "立体声")
                                LabeledContent("平衡",value:config.balance.formatted())
                            }
                        }
                    }
                }
            }
            Section {
                TimelineView(.periodic(from:.now,by:1)) { _ in
                    let session = AVAudioSession.sharedInstance()
                    VStack(spacing:10) {
                        ForEach(session.currentRoute.outputs,id:\.uid) { port in
                            LabeledContent(port.portName,value:port.portType.rawValue)
                        }
                        LabeledContent("会话采样率",value:"\(Int(session.sampleRate)) Hz")
                        LabeledContent("输出声道",value:String(session.outputNumberOfChannels))
                        LabeledContent("I/O 缓冲",value:String(format:"%.2f ms",session.ioBufferDuration*1000))
                        LabeledContent("系统输出延迟",value:String(format:"%.2f ms",session.outputLatency*1000))
                        if engine.processingRate>0 && engine.processingRate != session.sampleRate {
                            Text("处理与会话采样率不同，路径可能包含重采样。")
                        }
                    }
                }
            } header: { Text("03 · 系统音频会话") }
            footer: { Text("蓝牙编码、外部 DAC 最终采样率及端到端延迟未知。设备歌词偏移可在歌词同步校准中单独设置。") }
        }.navigationTitle("音频信号链")
    }
}

private struct TransitionPage: View {
    @Bindable var engine: AudioPlaybackEngine
    @State private var reset = false
    var body: some View {
        Form {
            Section("双声道 PCM · 需开启音效") {
                Toggle("合并为单声道",isOn:$engine.effects.mono)
                LabeledContent("声道平衡",value:String(format:"%+.2f",engine.effects.balance))
                Slider(value:$engine.effects.balance,in:-1...1,step:0.01) { Text("平衡") }
                    minimumValueLabel:{ Text("左") } maximumValueLabel:{ Text("右") }
                Button("居中") { engine.effects.balance = 0 }
            }
            Section {
                Toggle("开始播放时淡入",isOn:$engine.effects.fadeIn)
                Toggle("应用内暂停时淡出",isOn:$engine.effects.fadeOut)
            } header: { Text("独立音量过渡") }
            footer: { Text("来电、系统暂停与耳机断开立即停止。曲目之间仍使用标准切换。") }
            Button("重置音效及过渡",role:.destructive) { reset = true }
        }.navigationTitle("声道与过渡")
        .confirmationDialog("恢复默认配置并旁路音效？",isPresented:$reset) {
            Button("重置",role:.destructive) { engine.effects = Effects() }
        }
    }
}

private struct TimerPage: View {
    @Environment(PlaybackCoordinator.self) private var player
    @State private var minutes = 30
    @State private var fade = true
    var body: some View {
        let timer = player.sleep
        Form {
            Section {
                TimelineView(.periodic(from:.now,by:1)) { _ in
                    Text(timer.endTrack != nil ? "本曲结束后停止" : timer.deadline == nil ? "未开启" : clockText(Double(timer.remaining)))
                        .font(.largeTitle.monospacedDigit())
                }
                Button("取消定时") { timer.cancel() }
            }
            Section("分钟") {
                Picker("常用时长",selection:$minutes) {
                    ForEach([5,10,15,30,45,60,90],id:\.self) { Text("\($0) 分钟").tag($0) }
                    if ![5,10,15,30,45,60,90].contains(minutes) { Text("自定义").tag(minutes) }
                }
                Stepper("自定义 · \(minutes) 分钟",value:$minutes,in:1...1440)
                Toggle("最后 5 秒渐弱",isOn:$fade)
                Button("开始或更新定时") { timer.schedule(seconds:minutes*60,player:player,fade:fade) }
                if let song = player.current { Button("本曲结束后停止") { timer.afterTrack(song.id) } }
            }
        }.navigationTitle("睡眠定时器")
    }
}
