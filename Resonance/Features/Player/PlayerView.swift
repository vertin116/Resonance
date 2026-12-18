import SwiftUI

struct MiniPlayer: View {
    @Environment(PlaybackCoordinator.self) private var player

    var body: some View {
        if let track = player.current {
            HStack(spacing: ResonanceDesign.gap) {
                Button { player.expanded = true } label: {
                    HStack(spacing: 10) {
                        Cover(track: track, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(.headline)
                            if case .failed(let error) = player.engine.status {
                                Text(error).font(.caption).foregroundStyle(.red)
                            } else {
                                Text(track.performer).font(.caption).foregroundStyle(.secondary)
                            }
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }
                .accessibilityIdentifier("expand-player")
                PlayButton(size: 22)
                Button { player.step() } label: {
                    Image(systemName: "forward.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("下一首")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .overlay(alignment: .bottom) { TimelineBar(track: track, compact: true) }
            .modifier(FloatingSurface())
            .padding(.horizontal, 12).padding(.bottom, 5)

            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded {
                if $0.translation.height < -max(32, abs($0.translation.width) * 1.5) { player.expanded = true }
            })
        }
    }
}

private struct PlayButton: View {
    @Environment(PlaybackCoordinator.self) private var player
    var size: CGFloat
    var body: some View {
        let active = player.engine.wantsPlayback || player.interruption.requested
        Button { player.toggle() } label: {
            Image(systemName: active ? "pause.fill" : "play.fill")
                .font(.system(size: size, weight: .medium)).frame(width: max(size * 1.5, 44), height: max(size * 1.5, 44))
        }
        .accessibilityLabel(active ? "暂停" : "播放")
        .accessibilityIdentifier(active ? "pause-track" : "play-track")
    }
}

private struct TimelineBar: View {
    @Environment(PlaybackCoordinator.self) private var player
    let track: Track
    var compact = false
    @State private var draft: Double?
    @State private var seekFinished = false

    var body: some View {
        let seconds = draft ?? min(player.engine.seconds, track.duration)
        if compact {
            ProgressView(value: seconds, total: track.duration).padding(.horizontal, 16)
        } else {
            VStack(spacing: 4) {
                Slider(value: Binding(get: { seconds }, set: { draft = $0 }), in: 0...track.duration) { editing in
                    if !editing, let draft {
                        player.engine.seek(draft)
                        self.draft = nil
                        seekFinished.toggle()
                    }
                }
                .sensoryFeedback(.selection, trigger: seekFinished)
                .accessibilityLabel("播放进度")
                .accessibilityValue(clockText(seconds))
                HStack {
                    Text(clockText(seconds))
                    Spacer()
                    Text("−" + clockText(track.duration - seconds))
                }.font(ResonanceDesign.caption).foregroundStyle(draft == nil ? Color.secondary : Color.primary)
            }
        }
    }
}

struct PlayerView: View {
    let track: Track
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @AppStorage("vinyl") private var vinyl = false
    @State private var details = false
    @State private var sound = false
    @State private var editing: Track?
    @State private var queue = false
    @AppStorage("showLyrics") private var lyrics = false
    @AppStorage("lyBackground") private var movingBackground = true
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var matching: Track?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("backdropMode") private var backgroundMode = BackdropMode.flow
    @AppStorage("largeCover") private var immersive = false
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @State private var palette = CoverPalette.fallback
    @State private var saving = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var plain: Bool { opaque || contrast == .increased || appearance == .black }
    @State private var drag: CGFloat = 0
    private var dark: Bool { scheme == .dark }
    private var running: Bool { phase == .active && player.engine.wantsPlayback && player.engine.status == .playing && !reduced && !details && !queue && !sound && editing == nil && matching == nil }
    private var liked: Bool { player.library.liked.contains(track.id) }
    private var ink: Color { dark ? .white : .black }

    var body: some View {
        GeometryReader { proxy in
            let side = ResonanceDesign.cover(width:proxy.size.width, height:proxy.size.height, immersive:immersive)
            let stage = lyrics ? max(side, proxy.size.height * 0.51) : side
            ZStack {
                Backdrop(palette: palette, track: track, mode: plain ? .system : backgroundMode,
                         dark: dark, running: running && movingBackground && !saving && !plain)
                if lyrics { (dark ? Color.black : Color.white).opacity(opaque ? 1 : 0.2).ignoresSafeArea() }
                ScrollView {
                    VStack(spacing: 0) {
                        top
                        Spacer(minLength: 14)
                        ZStack {
                            ArtworkStage(track: track, size: side, vinyl: vinyl, running: running && !lyrics)
                                .contentShape(Rectangle())
                                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                                    if !lyrics && ResonanceDesign.skip(value.translation) {
                                        player.step(back: value.translation.width > 0)
                                    }
                                })
                                .opacity(lyrics ? 0 : 1).allowsHitTesting(!lyrics).accessibilityHidden(lyrics)
                            if lyrics { LyricsStage(song: track).id(track.id).transition(.opacity) }
                        }.frame(height: stage)
                            .animation(reduced ? nil : .easeInOut(duration: 0.24), value: lyrics)
                        Spacer(minLength: 18)
                        credits
                        TimelineBar(track: track).id(track.id).padding(.top, 14)
                        transport.padding(.vertical, 12)
                        bottom
                    }.padding(.horizontal, ResonanceDesign.margin(proxy.size.width)).padding(.bottom, 12)
                        .frame(minHeight: proxy.size.height)
                }.scrollBounceBehavior(.basedOnSize)
            }
            .foregroundStyle(ink).tint(ink)
            .buttonStyle(.plain)
            .offset(y: reduced ? 0 : drag)
            .simultaneousGesture(DragGesture(minimumDistance: 20).onChanged { gesture in
                if !lyrics && !type.isAccessibilitySize && gesture.startLocation.y < 90 &&
                    gesture.translation.height > abs(gesture.translation.width) {
                    drag = max(0, gesture.translation.height)
                }
            }.onEnded { _ in
                if drag > 95 { player.expanded = false }
                withAnimation(reduced ? nil : ResonanceDesign.settle) { drag = 0 }
            })
        }
        .task(id: player.library.artKey(track)) {
            let key = player.library.artKey(track)
            let colors = await PaletteCache.shared.palette(key)
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? nil : .easeInOut(duration: 0.65)) { palette = colors }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            saving = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .sensoryFeedback(ResonanceDesign.selection, trigger: vinyl)
        .sensoryFeedback(.selection, trigger: liked)
        .sheet(isPresented:$sound) {
            NavigationStack {
                SoundCenter().toolbar { Button("完成") { sound = false } }
            }
        }
        .sheet(isPresented: $details) { TrackDetails(track: track) }
        .sheet(item: $editing) { MetadataEditor($0, library: player.library) }
        .sheet(item: $matching) { MatchView(song: $0, kind: .metadata) }
        .sheet(isPresented: $queue) { QueueView().presentationDetents([.medium,.large]).presentationDragIndicator(.visible) }
    }

    private var top: some View {
        HStack {
            Button { player.expanded = false } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 44)
            }.accessibilityLabel("收起播放器").accessibilityIdentifier("collapse")
            Spacer()
            Button { if lyrics { lyrics = false } else { vinyl.toggle() } } label: {
                Label(lyrics ? "沉浸歌词" : (vinyl ? "黑胶唱片" : "专辑封面"),
                      systemImage: lyrics ? "text.quote" : (vinyl ? "record.circle" : "square.stack"))
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }.accessibilityIdentifier("style")
            Spacer()
            Menu {
                Button("歌曲信息", systemImage: "info.circle") { details = true }.accessibilityIdentifier("song-info")
                Button("音效中心",systemImage:"slider.horizontal.3") { sound = true }.accessibilityIdentifier("player-sound")
                Button("在线匹配歌曲信息", systemImage: "magnifyingglass") { matching = track }
                    .accessibilityIdentifier("match-song")
                Button("编辑歌曲信息", systemImage: "pencil") { editing = track }
                    .accessibilityIdentifier("edit-song")
                Button(immersive ? "标准封面" : "沉浸封面", systemImage: "rectangle.expand.vertical") {
                    vinyl = false
                    lyrics = false
                    immersive.toggle()
                }
                PlaylistActions(track: track)
                Button(liked ? "取消收藏" : "收藏", systemImage: "heart") { player.like(track) }
                Button(vinyl ? "显示专辑封面" : "显示黑胶唱片", systemImage: "record.circle") { lyrics = false; vinyl.toggle() }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            .accessibilityLabel("更多操作")
            .accessibilityIdentifier("more-song")
        }.font(.title3.weight(.medium))
    }

    private var credits: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(track.title).font(ResonanceDesign.title).lineLimit(type.isAccessibilitySize ? nil : 2).fixedSize(horizontal:false,vertical:true)
                Text(track.performer).font(.headline.weight(.regular)).opacity(0.8).lineLimit(1)
                if case .failed(let reason) = player.engine.status {
                    Text(reason + " · 请检查源文件，或从音乐库重新导入。").font(.footnote)
                } else {
                    let quality = [track.codec, track.bitDepth.map { "\($0) bit" },
                                   track.sampleRate.map { "\(($0 / 1000).formatted()) kHz" }]
                        .compactMap { $0 }.joined(separator: "  ·  ")
                    Text(quality.isEmpty ? "音质未知" : quality).font(.caption.monospacedDigit()).opacity(0.76)
                }
            }
            Spacer(minLength: 4)
            Button { player.like(track) } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel(liked ? "取消收藏" : "收藏")
        }
    }

    private var transport: some View {
        HStack {
            Menu {
                ForEach(PlayMode.allCases, id: \.self) { mode in
                    Button(mode.title, systemImage: mode.icon) { player.change(mode) }
                }
            } label: { Image(systemName: player.queue.mode.icon).frame(width: 44, height: 50) }
            .accessibilityLabel(player.queue.mode.title)
            Spacer()
            Button { player.step(back: true) } label: {
                Image(systemName: "backward.fill").font(.title2).frame(width: 44, height: 50)
            }.accessibilityLabel("上一首")
            Spacer()
            PlayButton(size: 31)
                .frame(width: 68, height: 68)
                .foregroundStyle(dark ? Color.black : Color.white)
                .background(ink, in: Circle())
            Spacer()
            Button { player.step() } label: {
                Image(systemName: "forward.fill").font(.title2).frame(width: 44, height: 50)
            }.accessibilityLabel("下一首").accessibilityIdentifier("next-track")
            Spacer()
            Button { queue = true } label: {
                Image(systemName: "list.bullet").frame(width: 44, height: 50)
            }.accessibilityLabel("播放队列").accessibilityIdentifier("queue")
        }.font(.title3)
    }

    private var bottom: some View {
        HStack {
            Button { lyrics.toggle() } label: {
                Label(lyrics ? "返回" : "歌词", systemImage: "quote.bubble").frame(minHeight: 44)
            }.accessibilityIdentifier("lyrics-mode")
            Spacer()
            Button { sound = true } label: {
                Image(systemName: ResonanceDesign.sound).frame(width:44,height:44)
            }.accessibilityLabel("音效中心").accessibilityIdentifier("quick-sound")
            Spacer()
            AirPlayPicker(lightIcons: dark).frame(width: 48, height: 44).accessibilityLabel("AirPlay")
            Spacer()
            Button { details = true } label: {
                Image(systemName:"info.circle").frame(width:44,height:44).accessibilityLabel("详情")
            }
        }.font(.headline).padding(.horizontal, 8)
    }
}

private struct QueueView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<UUID>()
    @State private var selecting = false
    @State private var clear = false
    @State private var adding = false
    @State private var naming = false
    @State private var name = ""
    @State private var notice: String?
    @State private var tracks = [UUID:Track]()

    var body: some View {
        let queue = player.queue
        let next = queue.upcoming
        NavigationStack {
            ScrollViewReader { proxy in
                VStack(spacing:0) {
                    actions(next)
                    List {
                        if let track = player.current {
                            Section("正在播放") {
                                HStack {
                                    Image(systemName:"waveform").foregroundStyle(.tint)
                                    title(track).foregroundStyle(.tint)
                                }.id("current")
                            }
                        }
                        Section("接下来 · \(next.count)") {
                            if next.isEmpty { Text("没有待播歌曲").foregroundStyle(.secondary) }
                            ForEach(next) { entry in
                                if let song = tracks[entry.track] { row(song,entry) }
                            }
                            .onMove { player.reorder(next,from:$0,to:$1) }
                        }
                        if queue.index > 0 {
                            Section("已播放") {
                                ForEach(queue.order.prefix(queue.index)) { entry in
                                    if let song = tracks[entry.track] {
                                        Button { jump(entry) } label: { title(song) }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .environment(\.editMode,.constant(.active))
                    .listStyle(.plain)
                }
                .toolbar {
                    ToolbarItem(placement:.topBarLeading) {
                        Button("定位当前",systemImage:"scope") { proxy.scrollTo("current",anchor:.top) }
                    }
                    ToolbarItem(placement:.topBarTrailing) {
                        Button("完成") { dismiss() }.accessibilityIdentifier("close-queue")
                    }
                }
            }
            .navigationTitle("播放队列 · \(queue.order.count) 首").navigationBarTitleDisplayMode(.inline)
            .onChange(of:player.library.tracks.count,initial:true) { _,_ in
                tracks = Dictionary(uniqueKeysWithValues:player.library.tracks.map { ($0.id,$0) })
            }
            .onChange(of:queue.current?.id) { _,_ in selected.removeAll() }
            .sheet(isPresented:$adding) { QueuePicker() }
            .confirmationDialog("清空待播歌曲？当前曲目会继续播放，音乐文件不会删除。",isPresented:$clear,titleVisibility:.visible) {
                Button("清空待播",role:.destructive) { player.removeEntries(Set(next.map(\.id))); selected.removeAll() }
            }
            .alert("保存队列为歌单",isPresented:$naming) {
                TextField("名称",text:$name)
                Button("取消",role:.cancel) {}
                Button("保存") {
                    do {
                        let songs = queue.order.compactMap { tracks[$0.track] }
                        guard songs.count == queue.order.count else { throw MusicError.missing }
                        try player.library.saveQueue(songs,name:name)
                        notice = "已保存到歌单"
                    } catch { notice = error.localizedDescription }
                }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            .alert("播放队列",isPresented:Binding(get:{notice != nil},set:{ if !$0 { notice = nil } })) {
                Button("好") {}
            } message: { Text(notice ?? "") }
        }
    }

    private func actions(_ next:[MusicQueue.Entry]) -> some View {
        HStack(spacing:0) {
            Menu {
                Picker("播放模式",selection:Binding(get:{player.queue.mode},set:{player.change($0)})) {
                    ForEach(PlayMode.allCases,id:\.self) { mode in
                        Label(mode.title,systemImage:mode.icon).tag(mode)
                    }
                }
            } label: {
                Label(player.queue.mode.title,systemImage:player.queue.mode.icon)
                    .frame(minHeight:44)
            }.accessibilityIdentifier("queue-mode")
            Spacer(minLength:2)
            if selecting {
                Button("移除 \(selected.count)") {
                    player.removeEntries(selected)
                    selecting = false
                    selected.removeAll()
                }.disabled(selected.isEmpty)
            } else {
                Button { adding = true } label: { icon("plus","添加歌曲") }
                Button { name = ""; naming = true } label: { icon("text.badge.plus","保存为歌单") }
                Button { clear = true } label: { icon("trash","清空待播") }.disabled(next.isEmpty)
            }
            Button(selecting ? "取消" : "多选") { selecting.toggle(); selected.removeAll() }.frame(minWidth:44,minHeight:44)
        }.padding(.horizontal,16).font(.subheadline.weight(.semibold))
    }

    private func icon(_ symbol:String,_ label:String) -> some View {
        Image(systemName:symbol).frame(width:44,height:44).accessibilityLabel(label)
    }

    private func jump(_ entry:MusicQueue.Entry) {
        if let i = player.queue.order.firstIndex(of:entry) { player.select(i); dismiss() }
    }
    private func title(_ track:Track) -> some View {
        VStack(alignment:.leading,spacing:2) {
            Text(track.title).font(.body.weight(.medium)).lineLimit(2)
            Text(track.performer).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
    }
    private func row(_ track:Track,_ entry:MusicQueue.Entry) -> some View {
        HStack(spacing:0) {
            Button {
                if selecting {
                    if !selected.insert(entry.id).inserted { selected.remove(entry.id) }
                } else { jump(entry) }
            } label: {
                if selecting { Image(systemName:selected.contains(entry.id) ? "checkmark.circle.fill" : "circle") }
                title(track)
            }.buttonStyle(.plain)
            if !selecting {
                Button {
                    if let offset = player.queue.upcoming.firstIndex(of:entry) { player.moveUpcoming([offset],to:0) }
                } label: { icon("text.line.first.and.arrowtriangle.forward","下一首播放") }
                Button { player.removeEntries([entry.id]) } label: { icon("xmark","移出队列") }
                    .accessibilityIdentifier("queue-remove")
            }
        }.buttonStyle(.borderless).listRowInsets(EdgeInsets(top:2,leading:18,bottom:2,trailing:8))
    }
}

private struct QueuePicker: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List(player.library.tracks.filter { query.isEmpty || $0.title.localizedStandardContains(query) || $0.performer.localizedStandardContains(query) }) { track in
                Button {
                    player.enqueue(track,next:false)
                    dismiss()
                } label: { Label(track.title + " · " + track.performer,systemImage:"plus.circle") }
            }.searchable(text:$query).navigationTitle("添加到队尾")
                .toolbar { Button("取消") { dismiss() } }
        }
    }
}
