import SwiftUI

@MainActor @Observable final class ImportModel {
    var picking = false
    private(set) var fraction = 0.0
    private(set) var label = ""
    private(set) var task: Task<Void,Never>?
    private(set) var running = false
    var report: String?
    var summary = ImportSummary()
    var policy = DuplicatePolicy.skip
    var replaceConfirmed = false

    private(set) var journal = ImportJournal()
    private var interrupted: ImportPhase?
    private var throttled = false
    private var live: LibraryRepository?
    private var linkingOnly = false
    var canResume: Bool { !running && !journal.sources.isEmpty && journal.phase.resumable }
    var hasFailures: Bool { !running && (!journal.failures.isEmpty || journal.phase == .failed) && !journal.sources.isEmpty }

    func restore(_ library: LibraryRepository) {
        guard !running, let record = ImportJournal.load(library.files) else { return }
        journal = record
        if journal.phase == .working { journal.phase = .suspended }
        summary = journal.summary
        fraction = Double(journal.processed) / Double(max(journal.total,1))
    }
    func memoryWarning() { throttled = true }
    func pause(_ phase: ImportPhase = .paused) {
        guard running else { return }
        interrupted = phase
        journal.phase = phase
        if !linkingOnly, let live { try? journal.save(live.files) }
        task?.cancel()
    }
    func cancel(_ db: LibraryRepository) {
        if running { pause(.cancelled) }
        else {
            journal.phase = .cancelled
            releaseInbox(db.files)
            journal.sources = []
            try? journal.save(db.files)
        }
    }
    func resume(_ library:LibraryRepository) {
        guard task == nil, canResume || hasFailures else { return }
        let saved = journal
        task = Task {
            defer { task = nil }
            let urls = await ImportJournal.resolve(saved.sources)
            _ = await run(urls,into:library,policy:saved.policy,previous:saved)
        }
    }
    func start(_ urls: [URL], into library: LibraryRepository) {
        guard !running, task == nil, !urls.isEmpty else { return }
        if canResume || journal.inbox != nil { report = "请先在批量导入中恢复或取消未完成的任务。"; return }
        let choice: DuplicatePolicy = policy == .replace && !replaceConfirmed ? .skip : policy
        replaceConfirmed = false
        task = Task {
            defer { task = nil; policy = .skip }
            let result = await run(urls,into:library,policy:choice)
            if !Task.isCancelled && (!result.errors.isEmpty || result.duplicates > 0 || urls.contains(where: { $0.pathExtension.lowercased() == "zip" || $0.hasDirectoryPath })) {
                report = result.text
            }
        }
    }

    private func inbox(_ files:MusicFiles,_ id:UUID) -> URL {
        files.root.deletingLastPathComponent().appendingPathComponent("ImportInbox").appendingPathComponent(id.uuidString)
    }
    private func releaseInbox(_ files: MusicFiles) {
        if let id = journal.inbox { try? FileManager.default.removeItem(at:inbox(files,id)); journal.inbox = nil }
    }
    func receive(_ urls:[URL],into library:LibraryRepository) async -> ImportSummary {
        guard !running,task == nil,!canResume,journal.inbox == nil,let first = urls.first else { return ImportSummary(errors:[TransferError.busy.localizedDescription]) }
        let id = UUID()
        let target = inbox(library.files,id)
        do {
            try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
            let root = first.deletingLastPathComponent()
            guard root.deletingLastPathComponent().standardizedFileURL.path == PackageFiles.staging.standardizedFileURL.path,
                  UUID(uuidString:root.lastPathComponent) != nil else { throw TransferError.path }
            try FileManager.default.moveItem(at:root,to:target)
            let inputs = urls.map { target.appendingPathComponent($0.lastPathComponent) }
            return await run(inputs,into:library,inboxID:id)
        } catch { return ImportSummary(errors:["传输文件接收失败 · " + error.localizedDescription]) }
    }

    func run(_ urls: [URL], into library: LibraryRepository, policy: DuplicatePolicy = .skip,
             previous:ImportJournal? = nil, inboxID:UUID? = nil, resourcesOnly:Bool = false) async -> ImportSummary {
        if running { return ImportSummary(errors:[TransferError.busy.localizedDescription]) }
        running = true
        linkingOnly = resourcesOnly
        live = library
        interrupted = nil
        throttled = false
        fraction = 0
        let files = library.files
        if previous == nil { releaseInbox(files) }
        journal = previous ?? ImportJournal(policy:policy,inbox:inboxID)
        journal.phase = .working
        journal.failures = [:]
        summary = journal.summary
        summary.errors = []
        label = "检查文件"
        let scope = urls.filter { $0.startAccessingSecurityScopedResource() }
        let background = ImportBackground.shared
        if !resourcesOnly { background.begin { [weak self] in self?.pause(.suspended) } }
        defer {
            scope.forEach { $0.stopAccessingSecurityScopedResource() }
            if !resourcesOnly { background.end(journal.phase == .done) }
            running = false
            live = nil
        }
        func check() throws {
            if interrupted != nil || Task.isCancelled { throw CancellationError() }
        }
        func checkpoint() throws {
            journal.summary = summary
            fraction = min(1,Double(journal.processed)/Double(max(journal.total,1)))
            if !resourcesOnly { background.update(journal.processed,total:journal.total) }
            if !resourcesOnly { try journal.save(files) }
        }
        func failure(_ key:String,_ url:URL,_ error:Error) {
            let code = (error as NSError).code
            let reason: String
            if [NSFileReadNoPermissionError,NSFileReadNoSuchFileError,NSFileNoSuchFileError].contains(code) {
                reason = "文件不可访问，请重新授权或选择文件"
            } else if code == NSFileWriteOutOfSpaceError { reason = TransferError.space.localizedDescription }
            else { reason = error.localizedDescription }
            journal.failures[key] = url.lastPathComponent + " · " + reason
            summary.errors.append(url.lastPathComponent + " · " + reason)
        }
        do {
            if previous == nil { journal.sources = await ImportJournal.capture(urls) }
            try checkpoint()
            let scratch = try PackageFiles.scratch()
            defer { try? FileManager.default.removeItem(at:scratch) }
            var items = [(String,URL)]()
            for (i,url) in urls.enumerated() {
                try check()
                do {
                    let batch = try await PackageFiles.list(url,scratch:scratch)
                    guard items.count + batch.count <= 8192 else { throw TransferError.size }
                    for file in batch {
                        if resourcesOnly && !LyricsRepository.isSidecar(file) && !PackageFiles.art.contains(file.pathExtension.lowercased()) { continue }
                        let relative: String
                        if file == url { relative = "" }
                        else if file.path.hasPrefix(scratch.path+"/") {
                            relative = file.path.dropFirst(scratch.path.count+1).split(separator:"/").dropFirst().joined(separator:"/")
                        } else { relative = String(file.path.dropFirst(url.path.count)) }
                        items.append(("\(i)/"+relative,file))
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { failure("source\(i)",url,error) }
            }
            let art = items.filter { PackageFiles.art.contains($0.1.pathExtension.lowercased()) }
            let sidecars = items.filter { LyricsRepository.isSidecar($0.1) }.sorted {
                let order = ["ttml","xml","elrc","lrc","txt"]
                return (order.firstIndex(of:$0.1.pathExtension.lowercased()) ?? 5) < (order.firstIndex(of:$1.1.pathExtension.lowercased()) ?? 5)
            }
            let audio = items.filter { !LyricsRepository.isSidecar($0.1) && !PackageFiles.art.contains($0.1.pathExtension.lowercased()) }
            let keys = Set(items.map(\.0))
            journal.total = keys.union(journal.completed.keys).union(journal.duplicates).count + journal.failures.count
            if journal.total == 0 { throw TransferError.format }
            var songs = Dictionary(uniqueKeysWithValues:library.tracks.map { ($0.id,$0) })
            var imported = [(URL,Track)]()
            for (key,url) in audio {
                if let id = journal.completed[key] ?? journal.planned[key], let track = songs[id] {
                    if journal.completed[key] == nil { journal.completed[key] = id; summary.songs += 1 }
                    imported.append((url,track))
                }
            }
            let pending = audio.filter { journal.completed[$0.0] == nil && !journal.duplicates.contains($0.0) }
            for (key,_) in pending where journal.planned[key] == nil { journal.planned[key] = UUID() }
            try checkpoint()
            let capacity = ProcessInfo.processInfo.physicalMemory >= 4_000_000_000 && ProcessInfo.processInfo.activeProcessorCount >= 4 ? 3 : 2
            for begin in stride(from:0,to:pending.count,by:16) {
                try check()
                let slice = Array(pending[begin..<min(begin+16,pending.count)])
                let inputs = slice.map { ($0.1,journal.planned[$0.0]!) }
                label = "复制、校验与读取标签 · " + inputs[0].0.lastPathComponent
                let heavy = await ImportWorkers.heavy(inputs.map(\.0))
                let ready = await ImportWorkers.run(inputs,files:files,limit:throttled ? 1 : (heavy ? 2 : capacity))
                if interrupted != nil || Task.isCancelled {
                    for item in ready { if let file = try? item.result.get() { try? files.remove(file.id) } }
                    throw CancellationError()
                }
                var entries = [(URL,ImportedFile)](), names = [String]()
                for item in ready {
                    let (key,url) = slice[item.offset]
                    switch item.result {
                    case .success(let file): entries.append((url,file)); names.append(key)
                    case .failure(let error): failure(key,url,error)
                    }
                }
                label = "提交音乐库"
                let results = library.commitFiles(entries,policy:policy)
                for (i,result) in results.enumerated() {
                    let key = names[i], url = entries[i].0
                    switch result {
                    case .success(let song):
                        journal.completed[key] = song.id
                        songs[song.id] = song
                        imported.append((url,song))
                        summary.songs += 1
                    case .failure(MusicError.duplicate):
                        journal.duplicates.insert(key)
                        summary.duplicates += 1
                    case .failure(let error): failure(key,url,error)
                    }
                }
                try checkpoint()
                await Task.yield()
            }
            let grouped = Dictionary(grouping:imported) { $0.0.deletingPathExtension().standardizedFileURL.path.lowercased() }
            let folders = Dictionary(grouping:imported) { $0.0.deletingLastPathComponent().standardizedFileURL.path }
            let pictures = art.sorted {
                let names = ["cover","folder","front","album"]
                return (names.firstIndex(of:$0.1.deletingPathExtension().lastPathComponent.lowercased()) ?? -1) <
                       (names.firstIndex(of:$1.1.deletingPathExtension().lastPathComponent.lowercased()) ?? -1)
            }
            for (i,item) in (sidecars + pictures).enumerated() {
                let (key,url) = item
                guard journal.completed[key] == nil else { continue }
                try check()
                label = "关联歌词与封面 · " + url.lastPathComponent
                do {
                    let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                    let shared = ["cover","folder","front","album"].contains(stem) && !LyricsRepository.isSidecar(url)
                    let folder = url.deletingLastPathComponent()
                    let nearby = folders[folder.standardizedFileURL.path] ?? []
                    let pool = audio.isEmpty ? library.tracks : nearby.map(\.1)
                    var review = false
                    func base(_ song:Track) -> String {
                        (library.profiles[song.id]?.stem ?? song.title).lowercased()
                    }
                    var matches = audio.isEmpty ? pool.filter { base($0) == stem } :
                        (grouped[url.deletingPathExtension().standardizedFileURL.path.lowercased()] ?? []).map(\.1)
                    if matches.isEmpty && shared {
                        if audio.isEmpty {
                            matches = pool.filter { !library.query($0).album.isEmpty &&
                                Discovery.normalize($0.record) == Discovery.normalize(folder.lastPathComponent) }
                            review = true
                        } else {
                            matches = pool
                            review = !ResourceMatch.sharedAlbum(matches.map { library.query($0) })
                        }
                    } else if matches.isEmpty {
                        let clean = ResourceMatch.clean(stem)
                        matches = pool.filter { ResourceMatch.clean(base($0)) == clean }
                        if matches.isEmpty {
                            let hint = FilenameHints.options(stem).first
                            let title = Discovery.normalize(hint?.0 ?? clean)
                            let artists = ResourceMatch.singers(hint?.1 ?? "")
                            matches = pool.filter { Discovery.normalize($0.title) == title &&
                                (artists.isEmpty || ResourceMatch.singers($0.performer) == artists) }
                            review = artists.isEmpty
                        }
                    }
                    guard !matches.isEmpty else { throw LyricFailure.ambiguous }
                    if !shared && matches.count > 1 { review = true }
                    if LyricsRepository.isSidecar(url) {
                        let version = try await LyricsRepository.file(url)
                        _ = try version.document()
                        for song in matches where song.modelContext === library.context {
                            let book = try library.lyrics.book(song)
                            if book.versions.contains(where:{ $0.raw == version.raw }) { continue }
                            if review || book.active != nil {
                                let hit = MetadataCandidate(fields:library.query(song),source:"本地文件",lyrics:version.raw,reason:url.lastPathComponent + " · 请核对版本")
                                library.batch.localReview(song,hit:hit,db:library)
                            } else {
                                try library.lyrics.add(version,to:song,select:false)
                                summary.lyrics += 1
                            }
                        }
                    } else {
                        let data = try await PackageFiles.cover(url)
                        for song in matches where song.modelContext === library.context && library.artKey(song).url == nil {
                            if review {
                                let hit = MetadataCandidate(fields:library.query(song),source:"本地文件",artwork:data,reason:url.lastPathComponent + " · 请核对专辑")
                                library.batch.localReview(song,hit:hit,db:library)
                            } else {
                                _ = try library.assignCover(data,to:song)
                                summary.covers += 1
                            }
                        }
                    }
                    journal.completed[key] = matches[0].id
                } catch is CancellationError { throw CancellationError() }
                catch { failure(key,url,error) }
                if i.isMultiple(of:16) { try checkpoint(); await Task.yield() }
            }
            try check()
            if !sidecars.isEmpty || !art.isEmpty { library.batch.save(library) }
            library.batch.refresh = UUID()
            journal.phase = summary.errors.isEmpty ? .done : (journal.completed.isEmpty ? .failed : .partial)
            if !imported.isEmpty && UserDefaults.standard.bool(forKey:"autoSuggest") {
                let ids = Set(imported.map { $0.1.id })
                Task {
                    let subset = library.tracks.filter { ids.contains($0.id) }
                    for start in stride(from:0,to:subset.count,by:32) {
                        let chunk = subset[start..<min(start+32,subset.count)].filter { $0.modelContext === library.context }
                        library.batch.enqueue(chunk,in:library,playback:false)
                        await Task.yield()
                    }
                }
            }
        } catch is CancellationError { journal.phase = interrupted ?? .cancelled }
        catch { summary.errors.append(error.localizedDescription); journal.phase = .failed }
        if journal.phase == .done || journal.phase == .cancelled {
            journal.sources = []
            releaseInbox(files)
            journal.planned = [:]
        }
        do { try checkpoint() } catch { report = "任务记录保存失败 · " + error.localizedDescription }
        return summary
    }
}

struct ImportDesk: View {
    @Environment(ImportModel.self) private var model
    @Environment(PlaybackCoordinator.self) private var player
    @State private var confirm = false
    @State private var discard = false
    var body: some View {
        @Bindable var imports = model
        Form {
            Section {
                Picker("完全相同的文件",selection:$imports.policy) {
                    ForEach(DuplicatePolicy.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
                }
                Button("选择文件、文件夹或 ZIP") {
                    if model.policy == .replace { confirm = true } else { model.picking = true }
                }
            } footer: {
                Text("仅按 SHA-256 判断重复。同名不同内容分别保留。ZIP 内同目录同名歌词和图片自动关联，共享图片仅为单一明确专辑补缺。请选文件夹或同时选择资源文件，单选音频无法读取相邻文件。更新相同副本保留原有编辑。")
            }.disabled(model.running || model.canResume)
            Section("最近一次导入") {
                if model.running || model.journal.total > 0 || model.canResume {
                    Text(model.journal.phase.rawValue).font(.headline)
                    Text("总计 \(model.journal.total) · 已处理 \(model.journal.processed) · 等待 \(max(0,model.journal.total-model.journal.processed))")
                }
                if model.running {
                    Text(model.label)
                    if model.journal.total > 0 { ProgressView(value:model.fraction) }
                    else { ProgressView() }
                    Button("暂停") { model.pause() }
                }
                if model.canResume { Button("恢复导入") { model.resume(player.library) } }
                if model.running || model.canResume { Button("取消导入",role:.destructive) { model.cancel(player.library) } }
                if !model.summary.errors.isEmpty {
                    NavigationLink("全部失败详情") {
                        List(model.summary.errors.indices,id:\.self) { Text(model.summary.errors[$0]) }
                    }
                    ShareLink("导出失败报告",item:model.summary.errors.joined(separator:"\n"))
                }
                Text(model.summary.text).accessibilityIdentifier("import-results")
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--motion-demo") {
                    Button("导入演示 ZIP") {
                        do {
                            let dir = try PackageFiles.scratch()
                            try DemoLibrary.artwork(0).write(to:dir.appendingPathComponent("cover.jpg"))
                            let zip = try PackageFiles.fixture(dir)
                            Task {
                                _ = await model.run([zip],into:player.library)
                                try? FileManager.default.removeItem(at:dir)
                            }
                        } catch { model.report = error.localizedDescription }
                    }.accessibilityIdentifier("sample-zip")
                }
                #endif
                if model.hasFailures && !model.canResume {
                    if model.journal.inbox != nil {
                        Button("丢弃失败的传歌暂存文件",role:.destructive) { discard = true }
                    }
                    Button("重试失败文件") { model.resume(player.library) }
                }
                NavigationLink("查看已有歌曲与重复项") { SpaceView() }
            }
        }.navigationTitle("批量导入")
        .confirmationDialog("确认用所选文件更新内容完全相同的副本？",isPresented:$confirm) {
            Button("确认并选择",role:.destructive) { model.replaceConfirmed = true; model.picking = true }
        }
        .confirmationDialog("丢弃未成功导入的传歌暂存文件？已导入的音乐将保留。",isPresented:$discard,titleVisibility:.visible) {
            Button("丢弃暂存",role:.destructive) { model.cancel(player.library) }
        }
        .onDisappear { if !model.running { model.policy = .skip } }
    }
}
