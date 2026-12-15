import SwiftUI
import SwiftData

struct LibraryView: View {
    var searchOnly = false
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(ImportModel.self) private var imports
    @State private var query = ""
    @State private var filter = ""
    @State private var category = "歌曲"
    @State private var scope = "全部"
    @State private var sort = "最近添加"

    private var results: [Track] {
        let tracks = player.library.tracks.filter { track in
            let fields: [String]
            switch scope {
            case "歌手": fields = [track.performer]
            case "专辑": fields = [track.record]
            case "歌曲": fields = [track.title]
            default: fields = [track.title, track.performer, track.record]
            }
            return filter.isEmpty || fields.contains {
                $0.localizedCaseInsensitiveContains(filter)
            }
        }
        switch sort {
        case "歌曲名称": return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "歌手名称": return tracks.sorted { $0.performer.localizedStandardCompare($1.performer) == .orderedAscending }
        case "时长": return tracks.sorted { $0.duration > $1.duration }
        default: return tracks
        }
    }

    var body: some View {
        let songs = results
        List {
            if !searchOnly {
                NavigationLink {
                    FavoritesView()
                } label: {
                    HStack {
                        Label("我的收藏", systemImage: "heart.fill")
                        Spacer()
                        Text(String(player.library.liked.count)).foregroundStyle(.secondary)
                    }
                }
                NavigationLink("智能歌单与筛选") { SmartLibrary() }
                NavigationLink {
                    PlaylistsView()
                } label: {
                    HStack {
                        Label("歌单", systemImage: "music.note.list")
                        Spacer()
                        Text(String(player.library.playlists.count)).foregroundStyle(.secondary)
                    }
                }.accessibilityIdentifier("playlists")
                Picker("分类", selection: $category) {
                    ForEach(["歌曲", "歌手", "专辑"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).listRowSeparator(.hidden)
            }
            if searchOnly {
                Picker("匹配范围", selection: $scope) {
                    ForEach(["全部", "歌曲", "歌手", "专辑"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).listRowSeparator(.hidden)
            }
            if imports.task != nil {
                VStack(alignment: .leading) {
                    Text(imports.label).lineLimit(1).font(.caption)
                    ProgressView(value: imports.fraction)
                    Button("取消导入", role: .cancel) { imports.task?.cancel() }
                }
            }
            if searchOnly && filter.isEmpty && !player.library.recent.isEmpty {
                Section("最近播放") { TrackRows(tracks: player.library.recent) }
            } else if songs.isEmpty {
                if filter.isEmpty {
                    ContentUnavailableView {
                        Label("音乐库为空", systemImage: "music.note.list")
                    } description: {
                        Text("导入后会在应用内保存独立副本。")
                    } actions: {
                        Button("导入音乐") { imports.picking = true }
                            .buttonStyle(.borderedProminent).disabled(imports.task != nil)
                    }
                } else { ContentUnavailableView.search(text: filter) }
            } else if category == "歌曲" {
                Section("\(songs.count) 首歌曲") { TrackRows(tracks: songs) }
            } else {
                let byArtist = category == "歌手"
                let groups = Dictionary(grouping: songs) { byArtist ? $0.artist?.id : $0.album?.id }
                let sections = groups.values.sorted {
                    let left = byArtist ? $0[0].performer : $0[0].record
                    let right = byArtist ? $1[0].performer : $1[0].record
                    return left.localizedStandardCompare(right) == .orderedAscending
                }
                ForEach(sections, id: \.first?.id) { group in
                    let first = group[0]
                    let title = byArtist ? first.performer : first.record
                    NavigationLink {
                        CategoryView(songs: group, title: title, artist: byArtist)
                    } label: {
                        HStack(spacing: 12) {
                            if byArtist { Cover(track: first, size: 52).clipShape(Circle()) }
                            else { Cover(track: first, size: 58) }
                            VStack(alignment: .leading) {
                                Text(title)
                                Text((byArtist ? "" : first.performer + " · ") + "\(group.count) 首")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(searchOnly ? "搜索" : "音乐库")
        .modifier(SearchField(enabled: searchOnly, query: $query))
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { filter = query.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: $sort) {
                        ForEach(["最近添加", "歌曲名称", "歌手名称", "时长"], id: \.self) { Text($0) }
                    }
                } label: { Label("排序", systemImage: "arrow.up.arrow.down") }
                if !searchOnly {
                    Menu {
                        Button("文件、文件夹或 ZIP") { imports.picking = true }
                        NavigationLink("Wi-Fi 传歌") { TransferView() }
                        NavigationLink("批量导入与重复处理") { ImportDesk() }
                    } label: { Label("导入音乐",systemImage:"plus") }
                        .disabled(imports.task != nil)
                }
            }
        }

    }
}

struct TrackRows: View {
    let tracks: [Track]
    @Environment(PlaybackCoordinator.self) private var player
    @State private var pending: Track?
    @State private var info: Track?
    @State private var editing: Track?
    @State private var scanning: Track?
    @State private var lyricsSong: Track?
    @State private var matching: Track?

    var body: some View {
        ForEach(tracks) { track in
            Button {
                start(track)
            } label: {
                HStack(spacing: 12) {
                    Cover(track: track, size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).lineLimit(2).font(.body.weight(.medium))
                        Text(track.performer).lineLimit(1).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if player.current?.id == track.id {
                        Image(systemName: player.engine.status == .playing ? "waveform" : "pause.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(clockText(track.duration)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("song-" + track.title)
            .contextMenu {
                Button("播放", systemImage: "play") { start(track) }
                Button("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") { player.enqueue(track, next: true) }
                Button("添加到队尾", systemImage: "text.append") { player.enqueue(track, next: false) }
                Button(player.library.liked.contains(track.id) ? "取消收藏" : "收藏", systemImage: "heart") { player.like(track) }
                PlaylistActions(track: track)
                Button("歌曲信息", systemImage: "info.circle") { info = track }
                Button("编辑歌曲信息", systemImage: "pencil") { editing = track }
                Button("管理歌词", systemImage: "text.quote") { lyricsSong = track }
                Button("在线匹配歌曲信息", systemImage: "magnifyingglass") { matching = track }
                Button("重新扫描音乐信息", systemImage: "arrow.clockwise") { scanning = track }
                Button("删除应用内副本", systemImage: "trash", role: .destructive) { pending = track }
            }
            .swipeActions {
                Button("删除", role: .destructive) { pending = track }
            }
        }
        .alert("删除应用内副本？", isPresented: Binding(get: { pending != nil },
                                               set: { if !$0 { pending = nil } }), presenting: pending) { track in
            Button("删除副本", role: .destructive) { player.delete(track) }
            Button("取消", role: .cancel) {}
        } message: { track in Text("将从音乐库和队列移除《\(track.title)》。原始文件会保留。") }
        .sheet(item: $info) { TrackDetails(track: $0) }
        .sheet(item: $editing) { MetadataEditor($0, library: player.library) }
        .sheet(item: $lyricsSong) { LyricsManager(song: $0) }
        .sheet(item: $matching) { MatchView(song: $0, kind: .metadata) }
        .sheet(item: $scanning) { track in NavigationStack { ScanView(single: track) } }
    }

    private func start(_ track: Track) {
        if let index = tracks.firstIndex(where: { $0.id == track.id }) {
            player.play(tracks, at: index)
        }
    }
}
