import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class BatchSearch {
    typealias Job = ResourceJournal.Entry
    var receipts = [ResourceJournal.Receipt]()
    var inventory: ResourceInventory?

    var refresh = UUID()
    var resumable:Bool { jobs.contains(where: \.queued) }
    func resume(_ library:LibraryRepository) {
        guard task == nil else { return }
        pending = jobs.indices.filter { jobs[$0].queued }
        start(library,defaults:.standard)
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
              ResourceMatch.same(query,best.fields),
              Discovery.normalize(best.fields.title) == Discovery.normalize(query.title),
              query.album.isEmpty || Discovery.normalize(query.album) == Discovery.normalize(best.fields.album),
              hits.dropFirst().allSatisfy({ best.score - $0.score >= 6 }),
              let doc = try? LyricsParser.parse(raw), doc.timed, doc.lines.count >= 4,
              let last = doc.lines.last?.start, last > length * 0.45, last <= length + 1 else { return false }
        return true
    }
    var wifiCheck: @Sendable () async -> Bool = { await ResourceNetwork.wifi() }
    private let provider: (any LyricsProvider)?
    init(provider: (any LyricsProvider)? = nil) { self.provider = provider }
    var total = 0
    var summary = "尚未扫描"

    func scan(_ songs: [Track], in library: LibraryRepository, verified:ResourceInventory? = nil) {
        guard task == nil else { return }
        jobs = jobs.filter { $0.review || $0.queued }
        let retained = Set(jobs.filter { !$0.local }.map { $0.song.uuidString + $0.kind.rawValue })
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
            if (incomplete || blank) && !retained.contains(song.id.uuidString + MatchKind.metadata.rawValue) { jobs.append(Job(song: song.id, kind: .metadata, query: query, duration: song.duration)) }
            let needsLyrics:Bool
            if let verified { needsLyrics = !verified.lyrics.contains(song.id) && !verified.broken.contains(song.id) }
            else { needsLyrics = (try? library.lyrics.book(song).active == nil) == true }
            if needsLyrics { noLyrics += 1 }
            if needsLyrics, !retained.contains(song.id.uuidString + MatchKind.lyrics.rawValue) {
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
        let missingArt = Set(songs.filter { library.artKey($0).url == nil }.map { $0.id })
        var indices = [String:Int]()
        for i in jobs.indices where !jobs[i].local { indices[jobs[i].song.uuidString + jobs[i].kind.rawValue] = i }
        for var job in scan.jobs where defaults.bool(forKey: job.kind.key) {
            job.automatic = true
            job.queued = true
            if job.kind == .metadata {
                guard !defaults.bool(forKey:"skipAutoCover"),missingArt.contains(job.song),
                      Date().timeIntervalSince1970 - defaults.double(forKey:"coverAttempt-" + job.song.uuidString) > 86400 else { continue }
                job.coverOnly = true
            } else if !playback && defaults.bool(forKey:"skipAutoLyrics") { continue }
            if playback && job.kind != .lyrics { continue }
            if job.kind == .lyrics {
                let key = "lyricAttempt-" + job.song.uuidString
                guard Date().timeIntervalSince1970 - defaults.double(forKey:key) > 86400 else { continue }
            }
            if let index = indices[job.song.uuidString + job.kind.rawValue] {
                guard !jobs[index].queued, !jobs[index].review, jobs[index].status != "搜索中", jobs[index].hits.isEmpty else { continue }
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
        else { total = pending.count; save(library) }
    }

    func run(_ library: LibraryRepository, lyricsOnly: Bool = false, coversOnly: Bool = false) {
        guard task == nil else { return }
        let missing = Set(library.tracks.filter { library.artKey($0).url == nil }.map { $0.id })
        pending = jobs.indices.filter { i in
            let job = jobs[i]
            return !job.local && !job.review && job.kind.enabled && (!lyricsOnly || job.kind == .lyrics)
                && (!coversOnly || (job.kind == .metadata && missing.contains(job.song)))
                && (selection.isEmpty || selection.contains(job.song))
        }
        for i in pending { jobs[i].coverOnly = coversOnly; jobs[i].automatic = false }
        start(library, defaults: .standard)
    }

    private func search(_ job:Job,query:SongFields,library:LibraryRepository) async throws -> [MetadataCandidate] {
        for attempt in 0...2 {
            do {
                if let provider, job.kind == .lyrics {
                    return try await provider.lyrics(for:query,duration:job.duration)
                }
                var hits = try await library.suggestions(job.kind,query:query,duration:job.duration)
                if hits.isEmpty && query != job.query {
                    hits = try await library.suggestions(job.kind,query:job.query,duration:job.duration)
                }
                return hits
            } catch {
                let transient:Bool
                switch error {
                case SearchFailure.limited, SearchFailure.status(503), SearchFailure.status(502): transient = true
                case let url as URLError: transient = [.timedOut,.networkConnectionLost,.cannotConnectToHost].contains(url.code)
                default: transient = false
                }
                guard transient && attempt < 2 else { throw error }
                try await Task.sleep(for:.seconds(2 << attempt))
            }
        }
        return []
    }

    private func start(_ library: LibraryRepository, defaults: UserDefaults) {
        guard !pending.isEmpty else { summary = "没有可处理的缺失项，请检查在线来源开关与选曲"; return }
        for i in pending { jobs[i].queued = true; jobs[i].status = "等待搜索" }
        save(library)
        count = 0
        total = pending.count
        paused = false
        task = Task {
            var cursor = 0
            let tracks = Dictionary(uniqueKeysWithValues:library.tracks.map { ($0.id,$0) })
            defer {
                paused = false
                for i in pending.dropFirst(cursor) { failed.insert(jobs[i].id); jobs[i].status = "未执行，可重新搜索" }
                for i in pending.dropFirst(cursor) { jobs[i].queued = false }
                pending.removeAll()
                save(library)
                refresh = UUID()
                task = nil
            }
            while cursor < pending.count {
                while paused && !Task.isCancelled { try? await Task.sleep(for:.milliseconds(250)) }
                if Task.isCancelled { break }
                let i = pending[cursor]
                failed.remove(jobs[i].id)
                cursor += 1
                let job = jobs[i]
                defer {
                    jobs[i].queued = false
                    jobs[i].updated = Date()
                    if cursor.isMultiple(of:16) { save(library) }
                }
                guard let track = tracks[job.song] ?? library.tracks.first(where:{ $0.id == job.song }),track.modelContext === library.context else {
                    jobs[i].status = "歌曲已移除"
                    count += 1
                    continue
                }
                if job.automatic && !defaults.bool(forKey:"autoSuggest") && !(job.kind == .lyrics && defaults.bool(forKey:"autoPlayLyrics")) {
                    jobs[i].status = "自动查找已关闭，已跳过"
                    count += 1
                    continue
                }
                if job.automatic && ((job.kind == .metadata && defaults.bool(forKey:"skipAutoCover")) ||
                    (job.kind == .lyrics && defaults.bool(forKey:"skipAutoLyrics") && !defaults.bool(forKey:"autoPlayLyrics"))) {
                    jobs[i].status = "自动查找已关闭，已跳过"
                    count += 1
                    continue
                }
                jobs[i].status = "搜索中"
                jobs[i].hits = []
                do {
                    guard defaults.bool(forKey: job.kind.key) else { throw SearchFailure.disabled }
                    if defaults.bool(forKey:"resourceWifi") {
                        guard await wifiCheck() else { throw TransferError.wifi }
                    }
                    try Task.checkCancellation()
                    guard track.modelContext === library.context else { throw MusicError.missing }
                    if job.kind == .metadata {
                        if job.coverOnly && library.artKey(track).url != nil {
                            jobs[i].status = "已有封面，已跳过"; count += 1; continue
                        }
                        defaults.set(Date().timeIntervalSince1970,forKey:"coverAttempt-" + job.song.uuidString)
                    }
                    if job.kind == .lyrics {
                        guard try library.lyrics.book(track).active == nil else {
                            jobs[i].status = "已有歌词，已跳过"
                            count += 1
                            continue
                        }
                        defaults.set(Date().timeIntervalSince1970, forKey: "lyricAttempt-" + job.song.uuidString)
                    }
                    let profile = library.profiles[track.id]
                    let stem = profile?.stem ?? job.query.title
                    let query = profile?.edits == nil ? ResourceMatch.query(job.query,stem:stem) : job.query
                    let hits = try await search(job,query:query,library:library)
                    try Task.checkCancellation()
                    guard track.modelContext === library.context,library.query(track) == job.query,
                          defaults.bool(forKey:job.kind.key) else { throw MusicError.missing }
                    let consistent = !query.artist.isEmpty && !job.query.artist.isEmpty &&
                        ResourceMatch.version(stem).subtracting(ResourceMatch.version(query.title + query.artist + query.album)).isEmpty
                    let high = consistent && (job.kind == .lyrics ? Self.confident(hits,query:query,duration:job.duration)
                        : ResourceMatch.cover(hits,query:query,duration:job.duration))
                    let flag = job.kind == .lyrics ? "applyExactLyrics" : "applyExactCover"
                    if high, defaults.bool(forKey:flag),let best = hits.first,
                       job.kind == .lyrics,let raw = best.lyrics,try library.lyrics.book(track).active == nil {
                        let version = LyricVersion(name:best.fields.title + " · " + best.source,source:.online,raw:raw)
                        try library.lyrics.add(version,to:track)
                        record(track,best,undo:version.id.uuidString,db:library)
                    } else if high, job.kind == .metadata, defaults.bool(forKey:flag),
                              let best = hits.first,let release = best.release,library.artKey(track).url == nil {
                        let data = try await Discovery().artwork(release)
                        try Task.checkCancellation()
                        guard track.modelContext === library.context, library.query(track) == job.query,
                              defaults.bool(forKey:flag),defaults.bool(forKey:job.kind.key) else { throw CancellationError() }
                        let key = try library.assignCover(data,to:track)
                        record(track,best,undo:key,db:library)
                    } else {
                        jobs[i].hits = Array(hits.prefix(3))
                        jobs[i].review = (hits.first?.score ?? 0) >= 55
                        if hits.isEmpty { failed.insert(job.id) }
                        jobs[i].status = hits.isEmpty ? "未找到资源" : jobs[i].review ?
                            (high ? "高置信 · 待确认" : "中等置信 · 待确认") : "未找到可靠版本"
                    }
                } catch {
                    failed.insert(job.id)
                    jobs[i].status = Task.isCancelled ? "已取消" : error.localizedDescription
                    if Task.isCancelled { break }

                }
                count += 1
                if i >= 50 && !jobs[i-50].local && !jobs[i-50].hits.isEmpty {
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
    @State private var picking = false
    @State private var reviewOnly = false
    @State private var linking = false
    private var db:LibraryRepository { player.library }
    private func prepare() {
        if batch.selection.isEmpty { batch.scan(db.tracks,in:db,verified:batch.inventory) }
    }
    private var overview:some View {
        Section("资源概览") {
            if let stats = batch.inventory {
                let n = db.tracks.count
                Text("共 \(n) 首 · 真实封面 \(stats.covers.count) · 缺图 \(max(0,n-stats.covers.count))")
                    .accessibilityIdentifier("resource-count")
                Text("歌词 \(stats.lyrics.count) · 缺词 \(max(0,n-stats.lyrics.count)) · 真实逐字 \(stats.words.count)")
                if !stats.broken.isEmpty { Text("有 \(stats.broken.count) 首的资源无法读取，请重扫或手动检查") }
            } else { ProgressView("正在核对本地文件") }
            let rows = batch.jobs
            let waiting = rows.filter { $0.queued && $0.status != "搜索中" }.count
            let done = rows.filter { $0.status.hasPrefix("已保存") }.count
            let skipped = rows.filter { $0.status.contains("跳过") || $0.status == "已拒绝" }.count
            Text("等待 \(waiting) · 处理中 \(rows.filter { $0.status == "搜索中" }.count) · 已补全 \(done) · 跳过 \(skipped) · 失败 \(batch.failed.count)").font(.footnote)
            Toggle("只看待审核 · \(rows.filter { $0.review }.count)",isOn:$reviewOnly)
        }
    }
    private var tools:some View {
        Section("本地资源与自动化") {
            NavigationLink("在线来源与自动补全") { LyricsSettings() }
            if let task = db.scanner.task {
                Button("停止重扫 · \(db.scanner.completed)/\(db.scanner.total)") { task.cancel() }
            } else {
                Button("重新扫描内嵌资源") {
                    db.scanner.run(db.tracks,player:player)
                    Task { await db.scanner.task?.value; batch.refresh = UUID() }
                }.disabled(batch.task != nil || linking)
            }
            if !db.scanner.report.isEmpty { Text(db.scanner.report).font(.footnote) }
            Button(linking ? "正在关联…" : "批量关联本地资源") { picking = true }
                .disabled(linking || batch.task != nil || db.scanner.task != nil)
            Text("选择含歌词和图片的文件夹或 ZIP。只关联资源，不导入音频。").font(.caption)
            NavigationLink("保存记录与撤销") {
                List(batch.receipts.reversed()) { receipt in
                    VStack(alignment:.leading) {
                        Text(receipt.title)
                        Text(receipt.source + " · " + receipt.version).font(.caption)
                        Text(receipt.date.formatted() + (receipt.confirmed ? " · 已确认" : " · 自动保存 \(receipt.score) 分")).font(.caption)
                        if receipt.undo != nil {
                            Button("撤销自动补全") { batch.undo(receipt,in:db); batch.refresh = UUID() }.disabled(batch.task != nil)
                        }
                    }
                }.navigationTitle("保存记录")
            }
        }
    }
    private var batch: BatchSearch { player.library.batch }
    var body: some View {
        List {
            Section {
                Text(batch.summary)
                if batch.resumable && batch.task == nil { Button("恢复中断的补全") { batch.resume(db) } }
                if let task = batch.task {
                    ProgressView(value: Double(batch.count), total: Double(max(batch.total,1)))
                    Text("已处理 \(batch.count) / \(batch.total)")
                    Button(batch.paused ? "继续补全" : "完成当前项后暂停") { batch.paused.toggle() }
                    Button("取消任务") { task.cancel() }
                } else {
                    Button("扫描缺失信息、封面和歌词") { batch.scan(db.tracks,in:db,verified:batch.inventory); batch.refresh = UUID() }
                        .accessibilityIdentifier("batch-scan")
                    if !batch.failed.isEmpty { Button("重试失败项") { batch.retryFailures(player.library) } }
                    if !batch.selection.isEmpty { Button("清除选曲 · \(batch.selection.count) 首") { batch.selection.removeAll() } }
                    Button("一键补全全部") { prepare(); batch.run(db) }.accessibilityIdentifier("resource-run")
                    Button("补全缺失封面") { prepare(); batch.run(db,coversOnly:true) }
                    Button("补全缺失歌词") { prepare(); batch.run(db,lyricsOnly:true) }
                }
            } footer: { Text("仅向已开启的来源发送歌名、歌手和专辑，可能包含文件名推断信息。点圆圈选曲，未选时处理列表中的全部歌曲。") }
            overview
            tools
            Section("候选审核与任务记录") {
                ForEach(reviewOnly ? batch.jobs.filter { $0.review } : batch.jobs) { job in
                    HStack {
                    Button {
                        if !batch.selection.insert(job.song).inserted { batch.selection.remove(job.song) }
                    } label: { Image(systemName:batch.selection.contains(job.song) ? "checkmark.circle.fill" : "circle").frame(width:44,height:44) }
                    .accessibilityLabel("选择 " + job.query.title).buttonStyle(.borderless).disabled(batch.task != nil)
                    Button { selected = job } label: {
                        VStack(alignment: .leading) {
                            Text(job.query.title).foregroundStyle(.primary).lineLimit(2)
                            Text((job.local ? "本地文件" : job.kind.rawValue) + " · " + job.status).font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                    if job.review {
                        Button("拒绝") {
                            if let i = batch.jobs.firstIndex(where:{ $0.id == job.id }) {
                                batch.jobs[i].hits = []
                                batch.jobs[i].review = false
                                batch.jobs[i].status = "已拒绝"
                                batch.save(db)
                            }
                        }.buttonStyle(.borderless)
                    }
                    }
                }
            }
        }
        .task(id:batch.refresh) {
            let result = await db.inventory()
            if !Task.isCancelled { batch.inventory = result }
        }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.folder,.zip,.image,.plainText,.xml] + ["lrc","ttml","elrc"].compactMap { UTType(filenameExtension:$0) },allowsMultipleSelection:true) { result in
            guard let urls = try? result.get() else { return }
            linking = true
            Task {
                let model = ImportModel()
                let outcome = await model.run(urls,into:db,resourcesOnly:true)
                batch.summary = outcome.text
                linking = false
            }
        }
        .navigationTitle("音乐库资源管理").navigationBarTitleDisplayMode(.inline)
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
    @AppStorage("resourceWifi") private var wifi = false
    @AppStorage("applyExactCover") private var cover = false
    @AppStorage("skipAutoCover") private var skipCover = false
    @AppStorage("skipAutoLyrics") private var skipLyrics = false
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
                Text("联网将发送标题、歌手、专辑及从文件名推断的查询词，封面服务接收发行标识。不会上传音频。可能产生流量和误配，可随时关闭。请仅保存有权使用的资源。").font(.footnote)
                Toggle("在线歌词 · LRCLIB", isOn: $lyrics)
                Toggle("精确匹配时自动保存缺失歌词",isOn:$applyExact).disabled(!lyrics)
                Toggle("音乐信息与封面 · MusicBrainz", isOn: $info)
                Toggle("导入后自动查找缺失项", isOn: $auto).disabled(!lyrics && !info)
                Toggle("自动查找封面",isOn:Binding(get:{ !skipCover },set:{ skipCover = !$0 })).disabled(!info || !auto)
                Toggle("自动查找歌词",isOn:Binding(get:{ !skipLyrics },set:{ skipLyrics = !$0 })).disabled(!lyrics || !auto)
                Toggle("仅 Wi-Fi 补全",isOn:$wifi)
                Toggle("有权离线保存时自动应用高置信封面",isOn:$cover).disabled(!info)
                Toggle("首次播放时查找缺失歌词", isOn: $automaticPlayback).disabled(!lyrics)
                Button(cleared ? "缓存已清理" : "清理网络缓存") { clear(); cleared = true }
            } footer: {
                Text("开启自动查找将发送对应歌曲的标题、歌手和专辑。自动歌词查询每首每天至多一次，结果见批量补全。封面来自 Cover Art Archive。默认逐项确认。自动保存只填补空缺，要求版本一致且时长相近，已保存信息不会随缓存清除。")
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
            for i in batch.jobs.indices where !batch.jobs[i].local { batch.jobs[i].hits = [] }
        }
    }
}
