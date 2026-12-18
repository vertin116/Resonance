import SwiftUI

@MainActor @Observable final class BatchSearch {
    struct Job: Identifiable {
        let id = UUID()
        let song: UUID
        let kind: MatchKind
        let query: SongFields
        let duration: Double
        var hits = [MetadataCandidate]()
        var status = "等待搜索"
    }
    var jobs = [Job]()
    var task: Task<Void,Never>?
    var count = 0
    private var pending = [Int]()
    var paused = false
    var failed = Set<UUID>()
    var selection = Set<UUID>()
    func retryFailures(_ library:LibraryRepository) {
        guard task == nil else { return }
        pending = jobs.indices.filter { failed.contains(jobs[$0].id) }
        start(library,defaults:.standard)
    }

    static func confident(_ hits:[MetadataCandidate],query:SongFields,duration:Double) -> Bool {
        guard let best = hits.first, let raw = best.lyrics, best.score >= 89,
              let length = best.duration, duration > 0, abs(length-duration) <= 2,
              !query.artist.isEmpty, !query.title.isEmpty,
              Discovery.normalize(best.fields.artist) == Discovery.normalize(query.artist),
              Discovery.normalize(best.fields.title) == Discovery.normalize(query.title),
              query.album.isEmpty || Discovery.normalize(query.album) == Discovery.normalize(best.fields.album),
              hits.dropFirst().allSatisfy({ best.score - $0.score >= 6 }),
              let doc = try? LyricsParser.parse(raw), doc.timed, doc.lines.count >= 4,
              let last = doc.lines.last?.start, last > length * 0.45, last <= length + 1 else { return false }
        return true
    }
    private let provider: (any LyricsProvider)?
    init(provider: (any LyricsProvider)? = nil) { self.provider = provider }
    var total = 0
    var summary = "尚未扫描"

    func scan(_ songs: [Track], in library: LibraryRepository) {
        guard task == nil else { return }
        jobs = []
        failed.removeAll()
        selection.removeAll()
        count = 0
        var missing = 0, noArt = 0, noLyrics = 0
        for song in songs {
            let query = library.query(song)
            let profile = library.profiles[song.id]
            let incomplete = query.artist.isEmpty || query.album.isEmpty || query.year.isEmpty ||
                (profile?.taggedTitle != true && query.title == profile?.stem)
            let blank = library.artKey(song).url == nil
            if incomplete { missing += 1 }
            if blank { noArt += 1 }
            if incomplete || blank { jobs.append(Job(song: song.id, kind: .metadata, query: query, duration: song.duration)) }
            if let book = try? library.lyrics.book(song), book.active == nil {
                noLyrics += 1
                jobs.append(Job(song: song.id, kind: .lyrics, query: query, duration: song.duration))
            }
        }
        summary = "信息缺失 \(missing) 首 · 无封面 \(noArt) 首 · 无歌词 \(noLyrics) 首"
    }

    // A scan is local. Automatic jobs must never start unrelated scanned rows.
    func enqueue(_ songs: [Track], in library: LibraryRepository, playback: Bool,
                 defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: playback ? "autoPlayLyrics" : "autoSuggest") else { return }
        let scan = BatchSearch()
        scan.scan(songs, in: library)
        for job in scan.jobs where defaults.bool(forKey: job.kind.key) {
            if playback && job.kind != .lyrics { continue }
            if job.kind == .lyrics {
                let key = "lyricAttempt-" + job.song.uuidString
                guard Date().timeIntervalSince1970 - defaults.double(forKey:key) > 86400 else { continue }
            }
            if let index = jobs.firstIndex(where: { $0.song == job.song && $0.kind == job.kind }) {
                guard !pending.contains(index), jobs[index].status != "搜索中", jobs[index].hits.isEmpty else { continue }
                jobs[index] = job
                pending.append(index)
            } else {
                pending.append(jobs.count)
                jobs.append(job)
            }
        }
        guard !pending.isEmpty else { return }
        summary = "补全记录 · " + String(jobs.count) + " 项"
        if task == nil { start(library, defaults: defaults) }
        else { total = pending.count }
    }

    func run(_ library: LibraryRepository, lyricsOnly: Bool = false) {
        guard task == nil else { return }
        pending = jobs.indices.filter { (!lyricsOnly || jobs[$0].kind == .lyrics) && (selection.isEmpty || selection.contains(jobs[$0].song)) }
        start(library, defaults: .standard)
    }

    private func start(_ library: LibraryRepository, defaults: UserDefaults) {
        count = 0
        total = pending.count
        paused = false
        task = Task {
            var cursor = 0
            defer {
                paused = false
                for i in pending.dropFirst(cursor) { failed.insert(jobs[i].id); jobs[i].status = "未执行，可重新搜索" }
                pending.removeAll()
                task = nil
            }
            while cursor < pending.count {
                while paused && !Task.isCancelled { try? await Task.sleep(for:.milliseconds(250)) }
                if Task.isCancelled { break }
                let i = pending[cursor]
                failed.remove(jobs[i].id)
                cursor += 1
                let job = jobs[i]
                guard let track = library.tracks.first(where: { $0.id == job.song }) else {
                    jobs[i].status = "歌曲已移除"
                    count += 1
                    continue
                }
                jobs[i].status = "搜索中"
                jobs[i].hits = []
                do {
                    guard defaults.bool(forKey: job.kind.key) else { throw SearchFailure.disabled }
                    if job.kind == .lyrics {
                        guard try library.lyrics.book(track).active == nil else {
                            jobs[i].status = "已有歌词，已跳过"
                            count += 1
                            continue
                        }
                        defaults.set(Date().timeIntervalSince1970, forKey: "lyricAttempt-" + job.song.uuidString)
                    }
                    let hits: [MetadataCandidate]
                    if let provider, job.kind == .lyrics {
                        hits = try await provider.lyrics(for: job.query, duration: job.duration)
                    } else {
                        hits = try await library.suggestions(job.kind, query: job.query, duration: job.duration)
                    }
                    try Task.checkCancellation()
                    guard track.modelContext === library.context else { throw MusicError.missing }
                    if job.kind == .lyrics,defaults.bool(forKey:"applyExactLyrics"),defaults.bool(forKey:job.kind.key),
                       Self.confident(hits,query:job.query,duration:job.duration),let best = hits.first,
                       library.query(track) == job.query,try library.lyrics.book(track).active == nil {
                        try library.confirm(best,for:track,keys:[],image:nil)
                        jobs[i].status = "已保存 · " + best.source
                    } else {
                        jobs[i].hits = Array(hits.prefix(3))
                        if hits.isEmpty { failed.insert(job.id) }
                        jobs[i].status = hits.isEmpty ? "服务返回空结果，点开修改条件" : "待确认 · \(jobs[i].hits.count) 项"
                    }
                } catch {
                    failed.insert(job.id)
                    jobs[i].status = Task.isCancelled ? "已取消" : error.localizedDescription
                    if Task.isCancelled { break }
                    if case SearchFailure.limited = error { break }
                }
                count += 1
                if i >= 50 && !jobs[i-50].hits.isEmpty {
                    jobs[i-50].hits = []
                    jobs[i-50].status = "已有候选，点开重新查询"
                }
                if count.isMultiple(of: 20) { await Task.yield() }
            }
        }
    }
}

struct BatchView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @State private var selected: BatchSearch.Job?
    private var batch: BatchSearch { player.library.batch }
    var body: some View {
        List {
            Section {
                Text(batch.summary)
                if let task = batch.task {
                    ProgressView(value: Double(batch.count), total: Double(max(batch.total,1)))
                    Text("已处理 \(batch.count) / \(batch.total)")
                    Button(batch.paused ? "继续补全" : "完成当前项后暂停") { batch.paused.toggle() }
                    Button("取消任务") { task.cancel() }
                } else {
                    Button("扫描缺失信息、封面和歌词") { batch.scan(player.library.tracks, in: player.library) }
                        .accessibilityIdentifier("batch-scan")
                    if !batch.failed.isEmpty { Button("重试失败项") { batch.retryFailures(player.library) } }
                    if !batch.selection.isEmpty { Button("清除选曲 · \(batch.selection.count) 首") { batch.selection.removeAll() } }
                    Button("仅搜索缺失歌词") { batch.run(player.library, lyricsOnly: true) }
                        .disabled(!batch.jobs.contains { $0.kind == .lyrics })
                    Button("批量搜索候选") { batch.run(player.library) }.disabled(batch.jobs.isEmpty)
                }
            } footer: { Text("扫描仅在本机进行。搜索使用已开启的来源，逐首发送标题、歌手和专辑。点左侧圆圈选择歌曲，未选时处理全部。仅在另行开启精确匹配自动保存时写入缺失歌词。") }
            Section("待确认与任务记录") {
                ForEach(batch.jobs) { job in
                    HStack {
                    Button {
                        if !batch.selection.insert(job.song).inserted { batch.selection.remove(job.song) }
                    } label: { Image(systemName:batch.selection.contains(job.song) ? "checkmark.circle.fill" : "circle").frame(width:44,height:44) }
                    .accessibilityLabel("选择 " + job.query.title).buttonStyle(.borderless).disabled(batch.task != nil)
                    Button { selected = job } label: {
                        VStack(alignment: .leading) {
                            Text(job.query.title).foregroundStyle(.primary).lineLimit(2)
                            Text(job.kind.rawValue + " · " + job.status).font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("批量补全").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { job in
            if let song = player.library.tracks.first(where: { $0.id == job.song }) {
                MatchView(song: song, kind: job.kind, initial: job.hits)
            } else { Text("歌曲已移除") }
        }
    }
}

struct LyricsSettings: View {
    @Environment(PlaybackCoordinator.self) private var player
    @AppStorage(ChineseDisplay.key) private var script = ChineseDisplay.simplified
    @AppStorage("applyExactLyrics") private var applyExact = false
    @AppStorage("lySize") private var size = 27.0
    @AppStorage("lyWeight") private var heavy = true
    @AppStorage("lySpacing") private var spacing = 22.0
    @AppStorage("lyOpacity") private var opacity = 0.46
    @AppStorage("lyBlur") private var blur = true
    @AppStorage("lyWord") private var words = true
    @AppStorage("lyRoman") private var roman = true
    @AppStorage("lyFollow") private var follow = true
    @AppStorage("lyOffset") private var offset = 0.0
    @AppStorage("lyBackground") private var moving = true
    @AppStorage("allow-LRCLIB") private var lyrics = false
    @AppStorage("allow-MusicBrainz") private var info = false
    @AppStorage("autoSuggest") private var auto = false
    @AppStorage("autoPlayLyrics") private var automaticPlayback = false
    @State private var cleared = false

    var body: some View {
        Form {
            Section("排版") {
                Picker("中文歌词",selection:$script) {
                    ForEach(ChineseDisplay.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Stepper("字号 · \(Int(size))", value: $size, in: 18...44)
                Toggle("加粗", isOn: $heavy)
                Stepper("行间距 · \(Int(spacing))", value: $spacing, in: 10...42, step: 2)
                LabeledContent("其他行") { Slider(value: $opacity, in: 0.28...0.8) }
                Toggle("柔和模糊", isOn: $blur)
            }
            Section("同步") {
                Toggle("逐字高亮", isOn: $words)
                Toggle("动态背景", isOn: $moving)
                NavigationLink("双语歌词与翻译") { TranslationPreferences() }
                Toggle("显示音译", isOn: $roman)
                Toggle("自动跟随", isOn: $follow)
                Stepper("默认偏移 \(offset, specifier: "%.1f") 秒", value: $offset, in: -10...10, step: 0.1)
            }
            Section {
                Toggle("在线歌词 · LRCLIB", isOn: $lyrics)
                Toggle("精确匹配时自动保存缺失歌词",isOn:$applyExact).disabled(!lyrics)
                Toggle("音乐信息与封面 · MusicBrainz", isOn: $info)
                Toggle("导入后自动查找缺失项", isOn: $auto).disabled(!lyrics && !info)
                Toggle("首次播放时查找缺失歌词", isOn: $automaticPlayback).disabled(!lyrics)
                Button(cleared ? "缓存已清理" : "清理网络缓存") { clear(); cleared = true }
            } footer: {
                Text("开启自动查找将发送对应歌曲的标题、歌手和专辑。自动歌词查询每首每天至多一次，结果见批量补全。封面来自 Cover Art Archive。默认逐项确认。自动保存只处理无歌词、版本一致且时长相近的高置信结果，已保存信息不会随缓存清除。")
            }
        }
        .onChange(of: automaticPlayback) { _, on in if !on { player.library.batch.task?.cancel() } }
        .onChange(of: auto) { _, on in if !on { player.library.batch.task?.cancel() } }
        .onChange(of: lyrics) { _, on in if !on { clear() } }
        .onChange(of: info) { _, on in if !on { clear() } }
        .navigationTitle("歌词与联网").navigationBarTitleDisplayMode(.inline)
    }

    private func clear() {
        let batch = player.library.batch
        batch.task?.cancel()
        Task {
            await PublicCatalog.shared.clear()
            await batch.task?.value
            batch.scan([], in: player.library)
        }
    }
}
