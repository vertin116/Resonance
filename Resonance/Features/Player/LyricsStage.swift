import SwiftUI

struct LyricReader: View {
    let doc: LyricsDocument
    let currentSong: Bool
    var onMode: (Karaoke.Mode) -> Void = { _ in }
    var style = KaraokeStyle()
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityVoiceOverEnabled) private var voice
    @AppStorage("lyRatio") private var ratio = 0.60
    @AppStorage("lyAlpha") private var alpha = 0.88
    @AppStorage("lySize") private var fontSize = 27.0
    @AppStorage("lyWeight") private var heavy = true
    @AppStorage("lySpacing") private var spacing = 22.0
    @AppStorage("lyOpacity") private var opacity = 0.46
    @AppStorage("lyBlur") private var blur = true
    @AppStorage("lyWord") private var words = true
    @AppStorage("lyTranslation") private var translation = true
    @AppStorage("lyRoman") private var roman = true
    @AppStorage("lyFollow") private var follow = true
    @AppStorage("lyOffset") private var offset = 0.0
    @ScaledMetric(relativeTo: .title2) private var scale = 1.0
    @AppStorage("centerLyrics") private var centered = false
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var browsing = false
    @State private var restore: Task<Void,Never>?
    @State private var snapped: Int?
    @State private var voices = [Int]()
    private var index: Int? { voices.first }
    private var mode: Karaoke.Mode {
        guard let i = index, doc.lines.indices.contains(i) else { return .line }
        return Karaoke.timeline(doc.lines[i], next:i+1 < doc.lines.count ? doc.lines[i+1] : nil,
                                enabled:words && !reduced,estimateAllowed:style.estimate && !doc.disableEstimate).0
    }
    @State private var interval = false

    private var engine: AudioPlaybackEngine { player.engine }
    private var moving: Bool { phase == .active && currentSong && engine.advancing }
    private var time: Double { currentSong ? engine.mediaTime + offset + engine.deviceAdvance : 0 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    // Short lyrics fit in a few screens. Give accessibility and ScrollViewReader
                    // real row sizes on the first pass, including multiline translations.
                    if doc.lines.count <= 12 {
                        VStack(spacing: spacing) { rows(proxy) }
                    } else {
                        LazyVStack(spacing: spacing) { rows(proxy) }
                    }
                }.padding(.vertical, 90).padding(.horizontal, 5)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                         .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.88),
                                         .init(color: .clear, location: 1)],
                                  startPoint: .top, endPoint: .bottom))
            .onScrollPhaseChange { _, next in
                if next == .interacting || next == .tracking || next == .decelerating {
                    restore?.cancel()
                    browsing = true
                } else if next == .idle && browsing {
                    restore = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { browsing = false }
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if browsing && doc.timed && currentSong {
                    Button("回到当前", systemImage: "scope") {
                        restore?.cancel()
                        browsing = false
                        center(proxy, index)
                    }.font(.caption.bold()).padding(.horizontal,12).frame(minHeight:44)
                        .background(.regularMaterial, in: Capsule()).accessibilityIdentifier("resume-follow")
                }
            }
            .overlay(alignment: .topLeading) {
                if interval && style.interval && doc.timed && moving && !browsing {
                    Image(systemName:"ellipsis").font(.headline).symbolEffect(.pulse,options:.repeating,isActive:!reduced).accessibilityLabel("间奏")
                }
            }
            .onChange(of: translation) { _,_ in
                if !browsing && follow && !voice { center(proxy,index) }
            }
            .onChange(of:mode,initial:true) { _, value in onMode(value) }
            .onChange(of: index) { previous, i in
                if snapped == i { snapped = nil; return }
                // The first row is already visible on entry. Animating a scroll to it
                // while inserting this view can compete with the player's transition.
                if previous == nil && i == 0 && doc.lines.count <= 12 { return }
                if !browsing && follow && !voice { center(proxy, i) }
            }
            .onChange(of: browsing) { _, manual in
                if !manual && snapped == nil && follow && !voice { center(proxy, index) }
            }
            .onDisappear { restore?.cancel() }
            .task(id: moving) {
                guard doc.timed, currentSong else { return }
                repeat {
                    let now = time
                    let position = Karaoke.voices(doc, at: now)
                    let gap = position.isEmpty && Karaoke.gap(doc,time:now)
                    if gap != interval { interval = gap }
                    if position != voices {
                        #if DEBUG
                        if ProcessInfo.processInfo.arguments.contains("--sync-demo"),
                           let i = position.first, let start = doc.lines[i].start {
                            engine.noteTransition((now+doc.offset-start)*1000)
                        }
                        #endif
                        voices = position
                    }
                    if !moving { return }
                    try? await Task.sleep(for: .milliseconds(16))
                } while !Task.isCancelled
            }
            .onChange(of:engine.jump) { _,_ in
                restore?.cancel()
                browsing = false
                voices = Karaoke.voices(doc,at:time)
                if follow && !voice, let i = voices.first {
                    snapped = i
                    var tx = Transaction(animation:nil)
                    tx.disablesAnimations = true
                    withTransaction(tx) { proxy.scrollTo(i,anchor:.center) }
                }
            }
            .onChange(of:engine.deviceAdvance) { _,_ in voices = Karaoke.voices(doc,at:time) }
            .onChange(of: engine.seconds) { _, _ in
                if !moving && currentSong { voices = Karaoke.voices(doc, at: time) }
            }
            .onChange(of: offset) { _, _ in voices = Karaoke.voices(doc, at: time) }
        }
    }

    private func rows(_ proxy: ScrollViewProxy) -> some View {
        ForEach(doc.lines.indices, id: \.self) { i in
            let line = doc.lines[i]
            let active = voices.contains(i) || !doc.timed
            let right = !line.singer.isEmpty && line.singer != doc.lines.first?.singer
            verse(line, active: active, right: right, next: i+1 < doc.lines.count ? doc.lines[i+1] : nil)
                .id(i)
                .accessibilityIdentifier("verse-\(i)")
                .contentShape(Rectangle())
                .onTapGesture {
                    if currentSong, let start = line.start {
                        engine.seek(min(player.current?.duration ?? start, max(0,start-doc.offset-offset-engine.deviceAdvance)))
                        browsing = false
                        center(proxy, i)
                    }
                }
                .accessibilityAddTraits(line.start == nil ? [] : .isButton)
        }
    }

    private func center(_ proxy: ScrollViewProxy, _ i: Int?) {
        guard let i else { return }
        withAnimation(reduced ? nil : .spring(duration: style.speed, bounce: style.theme == .movement ? 0.17 : 0.06)) {
            proxy.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 0.38))
        }
    }

    private func verse(_ line: LyricsLine, active: Bool, right: Bool, next: LyricsLine?) -> some View {
        let (kind,tokens) = Karaoke.timeline(line,next:next,enabled:active && words && !reduced,estimateAllowed:style.estimate && !doc.disableEstimate)
        let middle = centered && line.singer.isEmpty
        return VStack(alignment: right ? .trailing : (middle ? .center : .leading), spacing: 7) {
            Group {
                if !tokens.isEmpty {
                    KaraokeText(words:tokens,estimated:kind == .estimate,moving:moving,effects:style.effects,color:style.color) {
                        time + doc.offset
                    }
                } else { Text(line.text.isEmpty ? "•  •  •" : line.text) }
            }
            .font(.system(size: fontSize * scale, weight: heavy ? .bold : .medium, design: .rounded))
            .lineSpacing(3)
            if !line.harmony.isEmpty {
                if active && words && !reduced && !line.harmonyWords.isEmpty &&
                    line.harmonyWords.map(\.text).joined() == line.harmony {
                    KaraokeText(words:line.harmonyWords,estimated:false,moving:moving,effects:style.effects,color:style.color) {
                        time + doc.offset
                    }.font(.headline).opacity(0.84)
                } else { Text(line.harmony).italic().opacity(0.74) }
            }
            if translation && !line.translation.isEmpty {
                Text(verbatim:line.translation)
                    .font(.system(size:fontSize * scale * ratio, weight:active ? .semibold : .medium))
                    .lineSpacing(2).fixedSize(horizontal:false,vertical:true).opacity(alpha)
            }
            if roman && !line.pronunciation.isEmpty { Text(line.pronunciation).font(.subheadline).opacity(0.76) }
        }
        .multilineTextAlignment(right ? .trailing : (middle ? .center : .leading))
        .fixedSize(horizontal: false, vertical: true)
        .scaleEffect(active || reduced ? 1 : 0.94, anchor: right ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: right ? .trailing : (middle ? .center : .leading))
        .opacity(active ? 1 : (opaque || contrast == .increased ? 0.78 : max(0.36, opacity)))
        .blur(radius: active || opaque || contrast == .increased || !blur || browsing || style.theme == .minimal ? 0 : (translation && !line.translation.isEmpty ? 0 : min(0.65,style.softness)))
        .accessibilityElement(children: .combine)
    }
}

struct LyricsStage: View {
    let song: Track
    @Environment(PlaybackCoordinator.self) private var player
    @State private var model = LyricTranslation()
    @State private var projected: LyricsDocument?
    @AppStorage(ChineseDisplay.key) private var script = ChineseDisplay.simplified
    @State private var panel = false
    @State private var mode = Karaoke.Mode.line
    var style = KaraokeStyle()
    @State private var romanHelp = false
    @AppStorage("lyTarget") private var target = "zh-Hans"
    @AppStorage("lyMachine") private var allowed = true
    @AppStorage("lyAutomatic") private var automatic = false
    @AppStorage("lyHuman") private var human = true
    @State private var message = "还没有歌词"
    @State private var manage = false
    @State private var match = false
    @AppStorage("lyTranslation") private var translation = true
    @AppStorage("lyRoman") private var roman = true

    var body: some View {
        VStack(spacing: 0) {
            if let document = model.display {
                LyricReader(doc:projected?.id == document.id ? (projected ?? document) : document,currentSong:true,onMode:{ mode = $0 }).id(document.id)
                    .task(id:model.displayRevision.uuidString + script.rawValue) {
                        let choice = script
                        let worker = Task.detached(priority:.userInitiated) { choice.project(document) }
                        let value = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                        if !Task.isCancelled { projected = value }
                    }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--sync-demo") {
                    Button(player.engine.transitionReport) { player.engine.beginMeasurement() }
                        .font(.caption2).accessibilityIdentifier("transition-stats")
                }
                #endif
                if model.busy {
                    TranslationProgress(model:model).frame(minHeight:32)
                } else if let reason = model.message {
                    Button { panel = true } label: {
                        Label(reason,systemImage:"exclamationmark.circle").font(.caption).lineLimit(2)
                    }.accessibilityIdentifier("translation-error")
                } else {
                    HStack {
                        if document.timed { Text(mode.rawValue).accessibilityIdentifier("sync-mode") }
                        if translation && model.hasText && !model.attribution.isEmpty {
                            Text(model.attribution).accessibilityIdentifier("translation-origin")
                        }
                    }.font(.caption2).opacity(0.8)
                }
                HStack(spacing: 16) {
                    Button("译") {
                        if model.hasText && model.message == nil && !model.busy { translation.toggle() }
                        else { panel = true }
                    }.opacity(model.hasText && !translation ? 0.62 : 1)
                        .accessibilityLabel(model.hasText ? (translation ? "隐藏翻译" : "显示翻译") : "获取译文")
                        .accessibilityIdentifier("translate-toggle")
                    Button("音") {
                        if model.hasRoman { roman.toggle() } else { romanHelp = true }
                    }.opacity(roman && model.hasRoman ? 1 : 0.65)
                        .accessibilityLabel(model.hasRoman ? (roman ? "隐藏音译" : "显示音译") : "了解音译")
                    Button("译文选项",systemImage:"ellipsis.circle") { panel = true }
                        .labelStyle(.iconOnly).accessibilityIdentifier("translation-options")
                    Menu {
                        ForEach(LyricTheme.allCases,id:\.self) { item in Button(item.rawValue) { style.theme = item } }
                        Toggle("逐字动画",isOn:style.$words)
                        Toggle("智能估算",isOn:style.$estimate)
                    } label: { Image(systemName:"paintpalette") }
                        .accessibilityLabel("歌词主题").accessibilityIdentifier("lyric-theme")
                    Spacer()
                    Button("匹配", systemImage: "magnifyingglass") { match = true }.accessibilityIdentifier("find-lyrics")
                    Button("管理", systemImage: "slider.horizontal.3") { manage = true }.accessibilityIdentifier("manage-lyrics")
                }.font(.subheadline.bold()).frame(minHeight: 44).padding(.top, 4)
            } else {
                Spacer()
                Image(systemName: "text.quote").font(.largeTitle).padding(.bottom, 12)
                Text(message).font(.headline)
                Button("导入或手动添加歌词") { manage = true }.padding(.vertical)
                    .accessibilityIdentifier("manage-lyrics")
                Button("在线匹配歌词") { match = true }.accessibilityIdentifier("find-lyrics")
                Spacer()
            }
        }
        .sheet(isPresented: $manage) { LyricsManager(song: song) }
        .sheet(isPresented: $match) { MatchView(song: song, kind: .lyrics) }
        .sheet(isPresented:$panel) { TranslationPanel(model:model) }
        .alert("这份歌词没有音译",isPresented:$romanHelp) {
            Button("知道了",role:.cancel) {}
        } message: { Text("可导入含读音的 TTML 或带音译的多行 LRC。机器翻译不生成读音。") }
        .background {
            if let item = model.batch { TranslationRunner(model:model,item:item).id(item.id) }
        }
        .onDisappear { model.cancel() }
        .task(id:loadKey) {
            do {
                let book = try player.library.lyrics.book(song)
                let version = book.active
                let timing = version.flatMap { book.calibrations?[Calibration.key($0,song:song.id)] }
                await model.load(version,song:song.id,target:target,store:player.library.lyrics.translations,
                                 human:human,automatic:allowed && automatic,timing:timing)
                if !Task.isCancelled { message = model.message ?? "还没有歌词" }
            } catch {
                model.cancel()
                model.display = nil
                message = error.localizedDescription
            }
        }
    }

    private var loadKey: String {
        song.id.uuidString + target + (player.library.lyrics.revision[song.id]?.uuidString ?? "")
    }
}
