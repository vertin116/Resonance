import SwiftUI

struct MiniPlayer: View {
    @Environment(PlaybackCoordinator.self) private var player

    var body: some View {
        if let track = player.current {
            HStack(spacing: 12) {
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
            .background(Color(uiColor: .systemBackground).opacity(0.96))
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded {
                if $0.translation.height < -25 { player.expanded = true }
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
                    }
                }
                .accessibilityLabel("播放进度")
                .accessibilityValue(clockText(seconds))
                HStack {
                    Text(clockText(seconds))
                    Spacer()
                    Text("−" + clockText(track.duration - seconds))
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}

private struct FloatingSurface: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.1), radius: 8, y: 2)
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
    @State private var accent = Color.teal
    @State private var drag: CGFloat = 0
    private var dark: Bool { scheme == .dark }
    private var running: Bool { phase == .active && player.engine.wantsPlayback && player.engine.status == .playing && !reduced && !details && !queue }
    private var liked: Bool { player.library.liked.contains(track.id) }
    private var ink: Color { dark ? .white : .black }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width - 56, max(190, proxy.size.height * 0.46))
            ZStack {
                Backdrop(color: accent, dark: dark, running: running && movingBackground && !opaque)
                if lyrics { (dark ? Color.black : Color.white).opacity(opaque ? 1 : 0.2).ignoresSafeArea() }
                ScrollView {
                    VStack(spacing: 0) {
                        top
                        Spacer(minLength: 14)
                        ZStack {
                            ArtworkStage(track: track, size: side, vinyl: vinyl, running: running && !lyrics)
                                .opacity(lyrics ? 0 : 1).accessibilityHidden(lyrics)
                            if lyrics { LyricsStage(song: track).id(track.id).transition(.opacity) }
                        }.frame(height: side)
                            .animation(reduced ? nil : .easeInOut(duration: 0.24), value: lyrics)
                        Spacer(minLength: 26)
                        credits
                        TimelineBar(track: track).id(track.id).padding(.top, 14)
                        transport.padding(.vertical, 12)
                        bottom
                    }.padding(.horizontal, 28).padding(.bottom, 12)
                        .frame(minHeight: proxy.size.height)
                }.scrollBounceBehavior(.basedOnSize)
            }
            .foregroundStyle(ink).tint(ink)
            .buttonStyle(.plain)
            .offset(y: reduced ? 0 : drag)
            .simultaneousGesture(DragGesture(minimumDistance: 20).onChanged { gesture in
                if !lyrics && gesture.startLocation.y < side + 70 &&
                    gesture.translation.height > abs(gesture.translation.width) {
                    drag = max(0, gesture.translation.height)
                }
            }.onEnded { _ in
                if drag > 95 { player.expanded = false }
                withAnimation(reduced ? nil : .snappy) { drag = 0 }
            })
        }
        .task(id: player.library.artKey(track)) {
            let key = player.library.artKey(track)
            guard let url = key.url else {
                accent = Color(hue: key.hue, saturation: 0.6, brightness: 0.55)
                return
            }
            let rgb = await Task.detached(priority: .utility) { Backdrop.dominant(url) }.value
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? nil : .easeInOut(duration: 0.55)) {
                accent = Color(red: rgb[0], green: rgb[1], blue: rgb[2])
            }
        }
        .sensoryFeedback(.selection, trigger: vinyl)
        .sensoryFeedback(.selection, trigger: liked)
        .sheet(isPresented:$sound) {
            NavigationStack {
                SoundCenter().toolbar { Button("完成") { sound = false } }
            }
        }
        .sheet(isPresented: $details) { TrackDetails(track: track) }
        .sheet(item: $editing) { MetadataEditor($0, library: player.library) }
        .sheet(item: $matching) { MatchView(song: $0, kind: .metadata) }
        .sheet(isPresented: $queue) { QueueView() }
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
                Text(track.title).font(.title2.bold()).lineLimit(2)
                Text(track.performer).font(.headline.weight(.regular)).opacity(0.8).lineLimit(1)
                if case .failed(let reason) = player.engine.status {
                    Text(reason).font(.footnote)
                } else {
                    let quality = [track.codec, track.bitDepth.map { "\($0) bit" },
                                   track.sampleRate.map { "\(($0 / 1000).formatted()) kHz" }]
                        .compactMap { $0 }.joined(separator: "  ·  ")
                    Text(quality.isEmpty ? "音质未知" : quality).font(.caption.monospacedDigit()).opacity(0.76)
                }
            }
            Spacer()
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
            AirPlayPicker(lightIcons: dark).frame(width: 48, height: 44).accessibilityLabel("AirPlay")
            Spacer()
            Button { details = true } label: {
                Label("详情", systemImage: "waveform").frame(minHeight: 44)
            }
        }.font(.subheadline.weight(.medium))
    }
}

private struct QueueView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let songs = Dictionary(uniqueKeysWithValues: player.library.tracks.map { ($0.id, $0) })
        let next = player.queue.upcoming
        NavigationStack {
            List {
                if let track = player.current {
                    Section("正在播放") {
                        row(track).foregroundStyle(Color.accentColor)
                    }
                }
                Section {
                    if next.isEmpty { Text("没有待播歌曲").foregroundStyle(.secondary) }
                    ForEach(next) { entry in
                        if let track = songs[entry.track] {
                            Button {
                                if let i = player.queue.order.firstIndex(of: entry) {
                                    player.select(i)
                                    dismiss()
                                }
                            } label: { row(track) }.buttonStyle(.plain)
                        }
                    }
                    .onMove { player.moveUpcoming($0, to: $1) }
                    .onDelete { player.removeUpcoming($0) }
                } header: {
                    HStack {
                        Text("接下来 · \(next.count)")
                        Spacer()
                        if !next.isEmpty {
                            Button("清空") { player.removeUpcoming(IndexSet(integersIn: next.indices)) }
                        }
                    }
                }
                if player.queue.index > 0 {
                    Section("已播放") {
                        ForEach(player.queue.order.prefix(player.queue.index)) { entry in
                            if let track = songs[entry.track] {
                                Button {
                                    if let i = player.queue.order.firstIndex(of: entry) {
                                        player.select(i)
                                        dismiss()
                                    }
                                } label: { row(track) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }.listStyle(.plain).navigationTitle("播放队列")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }.accessibilityIdentifier("close-queue")
                    }
                }
        }
    }
    private func row(_ track: Track) -> some View {
        HStack(spacing: 12) {
            Cover(track: track, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title).font(.headline).lineLimit(2)
                Text(track.performer).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Text(clockText(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.contentShape(Rectangle())
    }
}
