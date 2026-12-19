import SwiftUI

extension LibraryRepository {
    func query(_ song: Track) -> SongFields {
        var fields = values(song)
        if fields.album == "未知专辑" { fields.album = "" }
        if fields.artist == "未知歌手" { fields.artist = "" }
        return fields
    }

    func suggestions(_ kind: MatchKind, query: SongFields, duration: Double,
                     progress: (@MainActor @Sendable (String) -> Void)? = nil) async throws -> [MetadataCandidate] {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--test-library") {
            if ProcessInfo.processInfo.arguments.contains("--mock-timeout") { throw URLError(.timedOut) }
            var fields = query
            fields.year = "2026"
            return [MetadataCandidate(fields: fields, source: "演示响应 · " + kind.rawValue,
                                      artwork: kind == .metadata ? DemoLibrary.artwork(0) : nil,
                                      lyrics: kind == .lyrics ? DemoLibrary.sample : nil,
                                      duration: duration, date: "2026-05-01", score: 96)]
        }
        #endif
        guard kind.enabled else { throw SearchFailure.disabled }
        var service = Discovery()
        service.progress = progress
        if kind == .lyrics {
            let pipeline = LyricsPipeline(sources: [.init(provider: service, enabled: kind.enabled)])
            return try await pipeline.lyrics(for: query, duration: duration)
        }
        return try await service.candidates(for: query, duration: duration)
    }

    func confirm(_ hit: MetadataCandidate, for song: Track, keys: Set<Int>, image: Data?) throws {
        if let raw = hit.lyrics {
            try lyrics.add(LyricVersion(name: hit.fields.title + " · " + hit.source, source: hit.source == "本地文件" ? .local : .online, raw: raw), to: song)
        } else {
            var fields = values(song)
            for i in keys where SongFields.keys.indices.contains(i) {
                let key = SongFields.keys[i]
                fields[keyPath: key] = hit.fields[keyPath: key]
            }
            try edit(song, fields: fields, jpeg: image)
        }
        batch.record(song,hit,db:self)
    }
}

private extension MetadataCandidate {
    var detail: String {
        let parts: [String?] = [source, lyricType.isEmpty ? nil : lyricType.replacingOccurrences(of:"逐字",with:"真实逐字"), date, duration.map(clockText)]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

struct MatchView: View {
    let song: Track
    let kind: MatchKind
    var initial: [MetadataCandidate] = []
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var query = SongFields(AudioTags(title: "", artist: "", album: "", duration: 0))
    @State private var hits = [MetadataCandidate]()
    @State private var task: Task<Void,Never>?
    @State private var stage = ""
    @State private var searched = false
    @State private var request = UUID()
    @State private var message: String?
    @State private var selected: MetadataCandidate?
    @AppStorage("allow-LRCLIB") private var allowLyrics = false
    @AppStorage("allow-MusicBrainz") private var allowInfo = false
    private var allowed: Bool { kind == .lyrics ? allowLyrics : allowInfo }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("允许访问 " + kind.rawValue, isOn: kind == .lyrics ? $allowLyrics : $allowInfo)
                    LabeledContent("歌曲名称") {
                        TextField("必填", text: $query.title).accessibilityIdentifier("query-title")
                    }
                    LabeledContent("歌手名称") { TextField("可选", text: $query.artist) }
                    LabeledContent("专辑名称") { TextField("可选", text: $query.album) }
                    if kind == .lyrics {
                        HStack {
                            Button("智能简化关键词") { query = LyricQuery(query).clean }
                            Spacer()
                            Menu("更多") {
                                Button("恢复原始条件") { query = player.library.query(song) }
                                Button("清空搜索条件") { query.title = ""; query.artist = ""; query.album = "" }
                            }
                        }.buttonStyle(.borderless)
                    }
                    let options = FilenameHints.options(player.library.profiles[song.id]?.stem ?? song.title)
                    if !options.isEmpty {
                        Menu("使用文件名建议") {
                            ForEach(options.indices, id: \.self) { i in
                                Button(options[i].0 + " · " + options[i].1) {
                                    query.title = options[i].0
                                    query.artist = options[i].1
                                }
                            }
                        }
                    }
                }
                .multilineTextAlignment(.trailing)
                .disabled(task != nil)
                Section {
                    if task != nil {
                        HStack { ProgressView(); Text(stage).font(.caption); Spacer(); Button("取消搜索") { stop() } }
                    } else {
                        Button(searched ? "重新搜索" : "搜索候选", systemImage: "magnifyingglass") { search() }
                            .disabled(!allowed || query.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("search-hits")
                    }
                } footer: {
                    Text(kind == .lyrics ? "搜索数据源 · LRCLIB。自动尝试上方文字的简化组合，时长仅在本机比对。请只保存有权使用的内容。" : "仅发送上方文字。封面来自 Cover Art Archive。请只保存有权使用的内容。")
                }
                if let message { Text(message).accessibilityIdentifier("search-message") }
                if !hits.isEmpty {
                    Section("候选 \(hits.count) 项 · 匹配置信度仅供参考") {
                        ForEach(hits) { hit in
                            Button { selected = hit } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(hit.fields.title).font(.headline)
                                        Text(hit.fields.artist + " · " + hit.fields.album).font(.subheadline)
                                        if let duration = hit.duration, kind == .lyrics {
                                            Text(String(format:"本地 %.2f s · 候选 %.2f s · 差 %+.2f s",song.duration,duration,duration-song.duration)).font(.caption)
                                        }
                                        if !hit.reason.isEmpty { Text(hit.reason).font(.caption) }
                                        Text(hit.detail)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(hit.source == "本地文件" ? "待审核" : "\(hit.score) 分").font(.caption.bold())
                                }
                            }.accessibilityIdentifier("candidate")
                        }
                    }
                }
            }
            .navigationTitle(kind == .lyrics ? "在线匹配歌词" : "在线匹配歌曲信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() }.accessibilityIdentifier("close-match") }
            .onAppear { query = player.library.query(song)
                let cached = player.library.batch.jobs.last { $0.song == song.id && $0.kind == kind }
                if allowed || initial.first?.source == "本地文件" { hits = initial.isEmpty ? (cached?.hits ?? []) : initial }
                searched = !hits.isEmpty }
            .onDisappear { stop() }
            .onChange(of: allowed) { _, value in
                if !value {
                    stop()
                    hits = []
                    player.library.batch.task?.cancel()
                    Task { await PublicCatalog.shared.clear() }
                }
            }
            .sheet(item: $selected) { hit in
                CandidatePreview(song: song, hit: hit) { selected = nil; dismiss() }
            }
        }
    }

    private func stop() { request = UUID(); task?.cancel(); task = nil }

    private func search() {
        stop()
        let token = request
        hits = []
        message = nil
        stage = "正在搜索"
        searched = true
        let input = query
        task = Task {
            defer { if token == request { task = nil } }
            do {
                let found = try await player.library.suggestions(kind, query: input, duration: song.duration) { value in
                    if token == request { stage = value }
                }
                guard token == request && !Task.isCancelled else { return }
                hits = found
                if hits.isEmpty { message = kind == .lyrics
                    ? "LRCLIB 未返回记录。请检查歌名顺序、尝试别名，或在歌词管理中导入 LRC、TTML。"
                    : "未返回记录，请移除专辑或改用其他歌名。" }
            } catch {
                guard token == request else { return }
                switch (error as? URLError)?.code {
                case .timedOut: message = "请求超时，请检查网络或稍后重试。"
                case .notConnectedToInternet, .networkConnectionLost:
                    message = "网络连接不可用，已保存的内容仍可离线使用。"
                default: message = error.localizedDescription
                }
            }
        }
    }
}

private struct CandidatePreview: View {
    let song: Track
    let hit: MetadataCandidate
    let done: () -> Void
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var image: Data?
    @State private var includeImage = false
    @State private var preview: LyricsDocument?
    @State private var fields = Set<Int>()
    @State private var message: String?
    private let labels = ["歌曲","歌手","专辑","专辑歌手","流派","发行年份"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(song.title + " · " + song.performer).font(.caption)
                    Text(hit.fields.title).font(.title2.bold())
                    if !hit.reason.isEmpty { Text(hit.reason).font(.footnote) }
                    Text(hit.fields.artist + " · " + hit.fields.album)
                    Text(hit.detail)
                        .font(.caption).foregroundStyle(.secondary)
                    if let duration = hit.duration, abs(duration-song.duration) > 5 {
                        Label("版本可能不同，本地时长 " + clockText(song.duration), systemImage: "exclamationmark.triangle")
                    }
                }
                if let raw = hit.lyrics {
                    if let preview, preview.timed {
                        Section("同步试听 · 使用本地音频") {
                            if player.current?.id == song.id {
                                Button(player.engine.wantsPlayback ? "暂停播放" : "继续播放") { player.toggle() }
                                TimelineView(.periodic(from:.now,by:0.033)) { _ in
                                    if let i = LyricsSynchronizer.line(preview, at: player.engine.mediaTime + player.engine.deviceAdvance) {
                                    Text(preview.lines[i].text).font(.headline).foregroundStyle(Color.accentColor)
                                    } else { Text("等待歌词开始") }
                                }
                            } else {
                                Button("切换到此歌曲并播放") {
                                    if let position = player.queue.order.firstIndex(where: { $0.track == song.id }) {
                                        player.select(position)
                                    } else {
                                        player.enqueue(song, next: true)
                                        if player.current?.id == song.id { player.toggle() } else { player.step() }
                                    }
                                }
                            }
                        }
                    }
                    Section("歌词预览 · 确认后新增版本") {
                        if let preview {
                            ForEach(preview.lines.indices.prefix(120), id: \.self) { i in
                                let line = preview.lines[i]
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    if let time = line.start {
                                        Button(clockText(time)) {
                                            player.engine.seek(max(0,time - preview.offset - player.engine.deviceAdvance))
                                        }.font(.caption.monospacedDigit()).buttonStyle(.borderless)
                                            .disabled(player.current?.id != song.id || time - preview.offset - player.engine.deviceAdvance > song.duration)
                                    }
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(line.text).font(.headline)
                                        if !line.translation.isEmpty {
                                            Text(line.translation).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        } else { Text(String(raw.prefix(6000))).textSelection(.enabled) }
                    }
                } else {
                    Section("只应用勾选项") {
                        if let image, let art = UIImage(data: image) {
                            HStack {
                                Image(uiImage: art).resizable().scaledToFit().frame(width: 110,height: 110).clipShape(.rect(cornerRadius: 8))
                                Toggle("专辑封面", isOn: $includeImage)
                            }
                            Text(hit.source == "本地文件" ? "本地文件" : "封面来源 · Cover Art Archive").font(.caption)
                        }
                        ForEach(SongFields.keys.indices, id: \.self) { i in
                            let value = hit.fields[keyPath: SongFields.keys[i]]
                            if !value.isEmpty {
                                Toggle(labels[i] + " · " + value, isOn: Binding(get: { fields.contains(i) }, set: { on in
                                    if on { fields.insert(i) } else { fields.remove(i) }
                                }))
                            }
                        }
                    }
                }
                if let message { Text(message).font(.footnote) }
            }
            .navigationTitle("预览并确认").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { dismiss() }.accessibilityIdentifier("close-preview")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        do {
                            try player.library.confirm(hit, for: song, keys: fields, image: includeImage ? image : nil)
                            player.publish()
                            done()
                        } catch { message = error.localizedDescription }
                    }.disabled(hit.lyrics == nil && fields.isEmpty && !includeImage)
                }
            }
            .task {
                image = hit.artwork
                if let raw = hit.lyrics {
                    preview = await Task.detached { try? ChineseDisplay.preference.project(LyricsParser.parse(raw)) }.value
                }
                if let id = hit.release {
                    do { image = try await Discovery().artwork(id) }
                    catch { message = "未取得封面 · " + error.localizedDescription }
                }
            }
        }
    }
}
