import SwiftUI
import UniformTypeIdentifiers

@MainActor private final class RefreshMeter {
    var start = 0.0
    var frames = 0
    var hz = 0.0
    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if now-start >= 1 {
            hz = now-start < 2 ? Double(frames)/(now-start) : 0
            #if DEBUG
            if hz > 0 { print("SYNC_HZ",hz) }
            #endif
            start = now
            frames = 0
        }
        frames += 1
    }
}

struct SyncPanel: View {
    let song: Track
    let version: LyricVersion
    let source: LyricsDocument
    let initial: Calibration
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lyOffset") private var global = 0.0
    @State private var draft = Calibration()
    @State private var history = [Calibration]()
    @State private var future = [Calibration]()
    @State private var preview: LyricsDocument?
    @State private var message = ""
    @State private var entry = ""
    @State private var index = 0
    @State private var last = 0
    @State private var a = 0
    @State private var b = 1
    @State private var heardA = ""
    @State private var heardB = ""
    @State private var single = ""
    @State private var diagnostics = false
    @State private var output = LyricExport("")
    @State private var export = false
    @State private var tab = 0
    @State private var initialized = false
    @State private var route = ""
    @State private var enabled = false
    @State private var device = 0.0
    @State private var meter = RefreshMeter()
    private var engine: AudioPlaybackEngine { player.engine }
    private var current: Bool { player.current?.id == song.id }
    private var compensation: Double { global + (enabled ? device : 0) }
    private func timestamp(_ i: Int) -> Double { (source.lines[i].start ?? 0) - source.offset }
    private func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of:",",with:".")) }
    private func update(_ next: Calibration, record: Bool = true) {
        do {
            let doc = try next.apply(source)
            if record && next != draft { history = Array(history.suffix(49)) + [draft]; future = [] }
            draft = next
            preview = doc
            message = ""
        } catch { message = "时间超出范围或歌词顺序冲突，修改未应用。" }
    }
    private func adjust(_ delta: Double) {
        var next = draft
        next.advance = (delta*1000).rounded()/1000
        update(next)
    }
    private func refreshRoute() {
        route = engine.outputID
        device = engine.deviceAdvance
        enabled = device != 0
    }
    private func save() {
        do {
            let repo = player.library.lyrics
            var book = try repo.book(song)
            guard let active = book.active, active.id == version.id, active.raw == version.raw, route == engine.outputID else {
                message = "歌词或设备已切换，请重新打开校准。"; return
            }
            var values = book.calibrations ?? [:]
            values[Calibration.key(version,song:song.id)] = draft
            book.calibrations = values
            try repo.write(book,for:song)
            if !route.isEmpty { engine.setAdvance(enabled ? device : 0) }
            dismiss()
        } catch { message = error.localizedDescription }
    }

    var body: some View {
        VStack(spacing:6) {
            if let preview, current {
                TimelineView(.animation(minimumInterval:1/60,paused:!engine.advancing)) { context in
                    let t = engine.mediaTime + compensation
                    let i = Karaoke.voices(preview,at:t).first
                    VStack {
                        if let i {
                            let line = preview.lines[i]
                            Text(line.text).font(.headline).lineLimit(2)
                            if !line.translation.isEmpty { Text(line.translation).font(.caption) }
                            if let j = LyricsSynchronizer.word(line,at:t+preview.offset) {
                                ProgressView(value:Karaoke.progress(line.words[j],at:t+preview.offset))
                                Text(line.words[j].text).font(.caption)
                            }
                        } else { Text("等待下一句") }
                    }.frame(maxWidth:.infinity,minHeight:90)
                    .onChange(of:context.date) { _,_ in if diagnostics { meter.tick() } }
                }.padding(.horizontal)
                if diagnostics {
                    TimelineView(.periodic(from:.now,by:0.5)) { _ in
                        Text(String(format:"%.2f s · %.1f Hz",engine.mediaTime,engine.advancing ? meter.hz : 0))
                            .font(.caption.monospacedDigit()).accessibilityIdentifier("sync-meter")
                    }
                }
                HStack {
                    Button("退 5 秒") { engine.seek(max(0,engine.mediaTime-5)) }.accessibilityIdentifier("sync-rewind")
                    Spacer()
                    Button(engine.wantsPlayback ? "暂停" : "播放") { player.toggle() }
                    Spacer()
                    Button("进 5 秒") { engine.seek(min(song.duration,engine.mediaTime+5)) }.accessibilityIdentifier("sync-forward")
                }.padding(.horizontal)
            } else { Text("请先播放本曲以实时预览").font(.caption) }
            Picker("校准方式",selection:$tab) {
                Text("偏移").tag(0)
                Text("双点").tag(1)
                Text("逐行").tag(2)
                Text("设备").tag(3)
            }.pickerStyle(.segmented).padding(.horizontal)
            if !message.isEmpty { Text(message).foregroundStyle(.red).font(.caption) }
            Form {
                switch tab {
                case 1: anchors
                case 2: rows
                case 3: outputs
                default: offsets
                }
                Section {
                    HStack {
                        Button("撤销") {
                            if let old = history.popLast() { future.append(draft); update(old,record:false) }
                        }.disabled(history.isEmpty)
                        Spacer()
                        Button("重做") {
                            if let next = future.popLast() { history.append(draft); update(next,record:false) }
                        }.disabled(future.isEmpty)
                        Spacer()
                        Button("还原时间轴") { update(Calibration()) }
                    }.buttonStyle(.borderless)
                    Button("导出校准后的 TTML") {
                        do { output = LyricExport(try preview?.timedExport() ?? ""); export = true }
                        catch { message = "存在负时间或无法保真的词标，请调整后再导出。" }
                    }
                }
                Toggle("同步诊断",isOn:$diagnostics)
                if diagnostics, let preview {
                    TimelineView(.periodic(from:.now,by:0.2)) { _ in
                        Text(report(preview)).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    ShareLink(item:report(preview)) { Label("导出诊断快照",systemImage:"square.and.arrow.up") }
                    Text("只记录内部时钟。刷新统计为诊断界面回调频率，无法测量人耳听到的演唱误差。")
                }
            }
        }
        .navigationTitle("歌词同步校准").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement:.confirmationAction) { Button("保存") { save() }.accessibilityIdentifier("save-sync") }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            b = max(0,source.lines.count-1)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--sync-demo") {
                diagnostics = true
                heardA = "0.1"
                heardB = String(timestamp(b)+0.5)
            }
            #endif
            update(initial,record:false)
            engine.updateOutput()
            refreshRoute()
        }
        .onChange(of:engine.outputID) { _,_ in refreshRoute() }
        .fileExporter(isPresented:$export,document:output,contentType:UTType(filenameExtension:"ttml") ?? .xml,defaultFilename:"Lyrics.ttml") {
            if case .failure(let error) = $0 { message = error.localizedDescription }
        }
    }

    private var offsets: some View {
        Section {
            Text(draft.advance == 0 ? "无额外偏移" : (draft.advance > 0 ? "歌词提前 " : "歌词延后 ") + String(format:"%.3f 秒",abs(draft.advance))).font(.headline.monospacedDigit())
            Slider(value:Binding(get:{ min(10,max(-10,draft.advance)) },set:{ adjust($0) }),in:-10...10,step:0.01)
            ForEach([0.1,0.5,0.01],id:\.self) { step in
                HStack {
                    Button("提前 \(step.formatted()) 秒") { adjust(draft.advance+step) }.accessibilityIdentifier("early-\(step)")
                    Spacer()
                    Button("延后 \(step.formatted()) 秒") { adjust(draft.advance-step) }.accessibilityIdentifier("late-\(step)")
                }.buttonStyle(.borderless)
            }
            HStack {
                TextField("秒数，正提前，负延后",text:$entry)
                Button("应用") { if let value = number(entry) { adjust(value) } else { message = "请输入有效秒数" } }
            }
            Toggle("本版本关闭逐字估算",isOn:Binding(get:{ draft.disableEstimate },set:{ value in
                var next = draft; next.disableEstimate = value; update(next)
            }))
            Text("歌词慢了选提前，歌词快了选延后。手动输入最多 ±120 秒。保存仅影响本曲当前歌词版本。")
        }
    }

    private func picker(_ title: String,_ selection: Binding<Int>) -> some View {
        Picker(title,selection:selection) {
            ForEach(source.lines.indices,id:\.self) { i in
                Text(String(format:"%.3f  ",timestamp(i))+String(source.lines[i].text.prefix(24))).tag(i)
            }
        }.pickerStyle(.navigationLink)
    }
    private func point(_ title: String,_ row: Binding<Int>,_ text: Binding<String>) -> some View {
        Section(title) {
            picker("原始行",row)
            TextField("实际演唱秒数",text:text)
            Button("取当前播放时间") { text.wrappedValue = String(format:"%.4f",engine.mediaTime) }.disabled(!current)
        }
    }
    @ViewBuilder private var anchors: some View {
        point("第一处",$a,$heardA)
        point("第二处",$b,$heardB)
        Button("预览双点校准") {
            guard let x = number(heardA), let y = number(heardB), x >= 0, y <= song.duration, y > x else {
                message = "请输入音乐时长内递增的实际时间"; return
            }
            do {
                var next = draft
                try next.fit(timestamp(a),timestamp(b),heardA:x,heardB:y)
                update(next)
            } catch { message = "锚点至少间隔 3 秒，速度差限 5%。请检查歌曲版本。" }
        }.accessibilityIdentifier("fit-sync")
        Text(String(format:"比例 %.6f · 提前 %+.3f 秒",draft.scale,draft.advance))
        Text("只用于线性漂移，会替代之前的逐行修订。分段错位请重新匹配版本。全局和设备偏移另计。")
    }
    private func move(_ delta: Double, through end: Int) {
        guard end >= index else { message = "结束行应在起始行之后"; return }
        var next = draft
        for i in index...end { next.shifts[i,default:0] += delta }
        update(next)
    }
    private var rowTime: Double { timestamp(index)*draft.scale-draft.advance+(draft.shifts[index] ?? 0) }
    @ViewBuilder private var rows: some View {
        picker("起始行",$index)
        Text(String(format:"修订后 %.3f 秒",rowTime))
        TextField("新的开始时间（秒）",text:$single)
        Button("修改单行") { if let t = number(single) { move(t-rowTime,through:index) } }
        Button("当前时间打点并前进一行") {
            move(engine.mediaTime+compensation-rowTime,through:index)
            if message.isEmpty && index+1 < source.lines.count { index += 1 }
        }.disabled(!current)
        picker("批量结束行",$last)
        Button("所选行提前 0.1 秒") { move(-0.1,through:last) }
        Button("所选行延后 0.1 秒") { move(0.1,through:last) }
    }
    @ViewBuilder private var outputs: some View {
        Text(engine.port)
        Text(String(format:"系统报告延迟 %.3f 秒，未自动补偿",engine.latency))
        Toggle("启用本设备偏移",isOn:$enabled).disabled(route.isEmpty)
        Text(String(format:"正提前，负延后  %+.2f 秒",device))
        Slider(value:$device,in:-2...2,step:0.01).disabled(!enabled)
        Button("重置设备偏移") { device = 0; enabled = false }
    }
    private func report(_ doc: LyricsDocument) -> String {
        let media = engine.mediaTime
        let t = media+compensation+doc.offset
        let i = Karaoke.voices(doc,at:media+compensation).first
        let line = i.map { doc.lines[$0] } ?? LyricsLine()
        let pair = Karaoke.timeline(line,next:nil,enabled:UserDefaults.standard.object(forKey:"lyWord") as? Bool ?? true,
            estimateAllowed:!doc.disableEstimate && (UserDefaults.standard.object(forKey:"lyEstimate") as? Bool ?? true))
        var effective = line
        effective.words = pair.1
        let j = LyricsSynchronizer.word(effective,at:t)
        let word = j.map { pair.1[$0] }
        let path = player.library.audio(song).pathExtension == "caf" && player.library.audio(song) != player.library.original(song) ? "Xiph PCM" : "AVPlayer"
        let format = version.raw.contains("<tt") ? "TTML" : source.lines.contains(where:{ !$0.words.isEmpty }) ? "Enhanced LRC" : "LRC"
        return """
        \(song.codec ?? "—") · \(path) · \(engine.port) · \(format)
        media \(media) · rate \(engine.rate) · effective \(t)
        row \(i ?? -1) · word \(j ?? -1) · \(pair.0.rawValue)
        \(word?.start ?? -1) … \(word?.end ?? -1) · fill \(word.map { Karaoke.progress($0,at:t) } ?? 0)
        file \(source.offset-version.adjustment) · legacy \(version.adjustment)
        advance \(draft.advance) · global \(global) · device \(enabled ? device : 0)
        scale \(draft.scale) · system latency \(engine.latency) · \(engine.advancing ? meter.hz : 0) Hz
        """
    }
}
