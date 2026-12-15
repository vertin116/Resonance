import SwiftUI

enum LyricTheme: String, CaseIterable {
    case natural = "原生简约", glow = "流光", movement = "动感", minimal = "极简", custom = "自定义"
}

struct KaraokeStyle: DynamicProperty {
    @AppStorage("lyTheme") var theme = LyricTheme.natural
    @AppStorage("lyEstimate") var estimate = true
    @AppStorage("lyWord") var words = true
    @AppStorage("lyWave") var wave = true
    @AppStorage("lyGlow") var glow = 0.5
    @AppStorage("lyWaveAmount") var waveAmount = 1.0
    @AppStorage("lyLift") var lift = 2.5
    @AppStorage("lyZoom") var zoom = 0.035
    @AppStorage("lyShake") var shake = false
    @AppStorage("lySpeed") var speed = 0.46
    @AppStorage("lySoftness") var softness = 0.3
    @AppStorage("lyInterval") var interval = true
    @AppStorage("lyTint") var tint = 0
    @AppStorage("lyBackground") var background = true
    @AppStorage("lyRatio") var ratio = 0.60
    @AppStorage("lyBlur") var blur = true
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorScheme) var scheme

    var effects: LyricEffects {
        var e = LyricEffects()
        switch theme {
        case .natural: e.lift = 1.6
        case .glow: e.lift = 2; e.glow = 0.52; e.wave = 1; e.zoom = 0.025
        case .movement: e.lift = 3; e.glow = 0.25; e.wave = 1.4; e.zoom = 0.045
        case .minimal: break
        case .custom: e.lift = lift; e.glow = glow; e.wave = waveAmount; e.zoom = zoom
        }
        if reduced { return LyricEffects() }
        if opaque { e.glow = 0 }
        if !wave { e.wave = 0 }
        e.shake = shake && (theme == .movement || theme == .custom)
        return e
    }

    var color: Color {
        if tint == 1 { return scheme == .dark ? .mint : Color(red:0,green:0.36,blue:0.35) }
        if tint == 2 { return scheme == .dark ? .yellow : Color(red:0.52,green:0.23,blue:0) }
        return .primary
    }

    func reset() {
        theme = .natural; estimate = true; words = true; wave = true; glow = 0.5; waveAmount = 1
        lift = 2.5; zoom = 0.035; shake = false; speed = 0.46; softness = 0.3
        interval = true; tint = 0; background = true; ratio = 0.60; blur = true
    }
}

struct LyricEffects {
    var lift = 0.0, glow = 0.0, wave = 0.0, zoom = 0.0
    var shake = false

    func displacement(_ word: LyricsWord, at time: Double) -> Double {
        let main = Karaoke.pulse(Karaoke.progress(word,at:time))
        let stop = word.end ?? word.start
        let around = (time-word.start+0.16) / (max(0,stop-word.start)+0.32)
        return main * lift + Karaoke.pulse(around) * wave
    }
}

private struct Cue: TextAttribute { let index: Int }

private struct WordFill: TextRenderer {
    let words: [LyricsWord]
    let estimated: Bool
    let time: Double
    let effects: LyricEffects
    let color: Color

    var displayPadding: EdgeInsets { EdgeInsets(top:10,leading:5,bottom:6,trailing:5) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var widths = [Int:CGFloat]()
        for row in layout {
            for run in row {
                if let id = run[Cue.self]?.index { widths[id,default:0] += run.typographicBounds.rect.width }
            }
        }
        var offsets = [Int:CGFloat]()
        for row in layout {
            for run in row {
                guard let i = run[Cue.self]?.index, words.indices.contains(i) else { context.draw(run); continue }
                let word = words[i], rect = run.typographicBounds.rect
                let amount = Karaoke.progress(word,at:time)
                let width = min(rect.width,max(0,(widths[i] ?? 0)*amount - offsets[i,default:0]))
                offsets[i,default:0] += rect.width
                let pulse = Karaoke.pulse(amount)
                let sustain = Karaoke.longNote(word,estimated:estimated)
                let breath = sustain ? 1 - 0.18*cos(amount * .pi * 4) : 1
                let scale = 1 + min(effects.zoom*breath,3 / max(1,Double(rect.width))) * pulse
                let lift = effects.displacement(word,at:time)
                var base = context
                base.translateBy(x:rect.midX + (effects.shake ? sin(amount*4 * .pi)*pulse*0.7 : 0),y:rect.midY-lift)
                base.scaleBy(x:scale,y:scale)
                base.translateBy(x:-rect.midX,y:-rect.midY)
                if width < rect.width {
                    var dim = base
                    dim.opacity *= 0.34
                    dim.draw(run)
                }
                guard width > 0 else { continue }
                let rtl = word.text.unicodeScalars.contains { (0x590...0x8ff).contains($0.value) }
                if width < rect.width {
                    let x = rtl ? rect.maxX-width : rect.minX
                    base.clip(to:Path(CGRect(x:x,y:rect.minY-4,width:width,height:rect.height+8)))
                }
                if effects.glow > 0, sustain, pulse > 0.01 {
                    base.addFilter(.shadow(color:color.opacity(effects.glow*pulse*breath),radius:3))
                }
                base.draw(run)
            }
        }
    }
}

struct KaraokeText: View {
    let words: [LyricsWord]
    let estimated: Bool
    let moving: Bool
    let effects: LyricEffects
    let color: Color
    let clock: () -> Double
    var body: some View {
        let text = words.indices.reduce(Text("")) { result,i in
            result + Text(verbatim:words[i].text).customAttribute(Cue(index:i))
        }
        TimelineView(.animation(minimumInterval:1/60,paused:!moving)) { _ in
            text.foregroundStyle(color).textRenderer(WordFill(words:words,estimated:estimated,time:clock(),
                                                              effects:effects,color:color))
        }
    }
}

struct AnimationSettings: View {
    private var style = KaraokeStyle()
    @Environment(\.scenePhase) private var phase
    private let sample = [LyricsWord(text:"风",start:0,end:0.7),LyricsWord(text:"吹过",start:0.7,end:1.4),
                          LyricsWord(text:"海",start:1.4,end:3.5),LyricsWord(text:"面",start:3.5,end:4.2)]
    var body: some View {
        Form {
            Section("实时预览") {
                VStack(alignment:.leading,spacing:5) {
                    if style.words {
                        KaraokeText(words:sample,estimated:false,moving:phase == .active && !style.reduced,
                                    effects:style.effects,color:style.color) {
                            Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:4.6)
                        }.font(.largeTitle.bold())
                    } else { Text("风吹过海面").font(.largeTitle.bold()) }
                    Text("Wind over the sea").font(.system(size:32*style.ratio))
                }.padding(.vertical,6)
                Picker("主题",selection:style.$theme) {
                    ForEach(LyricTheme.allCases,id:\.self) { theme in Text(theme.rawValue).tag(theme) }
                }.accessibilityIdentifier("theme-picker")
            }
            Section {
                Toggle("逐字动画",isOn:style.$words)
                Toggle("智能估算",isOn:style.$estimate).disabled(!style.words)
                Toggle("波浪浮动",isOn:style.$wave)
                Toggle("间奏提示",isOn:style.$interval)
                Toggle("动态背景",isOn:style.$background)
                Toggle("时间轴轻颤",isOn:style.$shake)
            } footer: { Text("有词标时使用真实时间。普通逐行歌词可估算视觉进度，不代表实际演唱。轻颤只在动感和自定义主题按歌词时间触发。") }
            Section("阅读") {
                Picker("高亮颜色",selection:style.$tint) {
                    Text("自动").tag(0); Text("薄荷").tag(1); Text("琥珀").tag(2)
                }
                LabeledContent("滚动时长") { Slider(value:style.$speed,in:0.2...0.85) }
                LabeledContent("其他行模糊") { Slider(value:style.$softness,in:0...0.8) }
                LabeledContent("译文字号") { Slider(value:style.$ratio,in:0.5...0.65) }
            }
            if style.theme == .custom {
                Section("自定义") {
                    LabeledContent("发光") { Slider(value:style.$glow,in:0...0.75) }
                    LabeledContent("波浪") { Slider(value:style.$waveAmount,in:0...1.5) }
                    LabeledContent("浮动") { Slider(value:style.$lift,in:0...3) }
                    LabeledContent("缩放") { Slider(value:style.$zoom,in:0...0.05) }
                }
            }
            Button("恢复动画默认值") { style.reset() }
        }.navigationTitle("歌词动画")
    }
}
