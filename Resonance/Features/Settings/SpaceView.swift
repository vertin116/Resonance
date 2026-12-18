import SwiftUI

enum StorageCategory: String, CaseIterable, Sendable {
    case audio = "音频副本", pcm = "Ogg 解码缓存", art = "封面", lyrics = "歌词文件", translations = "译文文件"
    case backups = "临时备份归档", inbox = "待导入传歌文件", other = "任务与其他资源"
    case database = "数据库与索引", temporary = "导入临时文件", network = "网络缓存（内存）"
}

struct StorageStats: Sendable {
    var sizes = [StorageCategory:Int64]()
    var total: Int64 { sizes.filter { $0.key != .network }.values.reduce(0,+) }

    static func scan(_ files: MusicFiles) async -> StorageStats {
        var result = StorageStats()
        let fm = FileManager.default
        let parent = files.root.deletingLastPathComponent()
        let inbox = parent.appendingPathComponent("ImportInbox")
        for base in [files.root,PackageFiles.staging,inbox] {
            guard let paths = fm.enumerator(at:base,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey]) else { continue }
            while let url = paths.nextObject() as? URL {
                if Task.isCancelled { return result }
                guard let info = try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]), info.isRegularFile == true else { continue }
                let category: StorageCategory
                if base == inbox { category = .inbox }
                else if base == PackageFiles.staging {
                    category = ["Resonance-Full.zip","Resonance-Light.zip"].contains(url.lastPathComponent) ? .backups : .temporary
                }
                else if url.lastPathComponent == "playback.caf" { category = .pcm }
                else if url.lastPathComponent == "lyrics.json" { category = .lyrics }
                else if url.pathExtension == "json" { category = .translations }
                else if url.pathExtension == "jpg" { category = .art }
                else if url.lastPathComponent == "audio" || url.lastPathComponent.hasPrefix("audio.") { category = .audio }
                else { category = .other }
                result.sizes[category,default:0] += Int64(info.fileSize ?? 0)
            }
        }
        for path in (try? fm.contentsOfDirectory(at:parent,includingPropertiesForKeys:nil)) ?? [] {
            let bytes = Int64((try? path.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
            if path.lastPathComponent.hasPrefix("Music.store") { result.sizes[.database,default:0] += bytes }
            if path.lastPathComponent == "ImportTask.json" { result.sizes[.other,default:0] += bytes }
            if path.pathExtension == "jpg" { result.sizes[.art,default:0] += bytes }
        }
        result.sizes[.network] = Int64(await PublicCatalog.shared.storedBytes())
        return result
    }

    static func caches(_ root: URL) async -> [(URL,Int64)] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? []
        return dirs.compactMap { dir -> (URL,Int64)? in
            guard UUID(uuidString:dir.lastPathComponent) != nil,
                  dir.resolvingSymlinksInPath().standardizedFileURL.path == dir.standardizedFileURL.path else { return nil }
            let url = dir.appendingPathComponent("playback.caf")
            guard let bytes = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize else { return nil }
            return (url,Int64(bytes))
        }
    }

    @MainActor static func trim(_ player: PlaybackCoordinator, bytes: Int64) async {
        let paths = await caches(player.library.files.root)
        var total = paths.reduce(Int64(0)) { $0 + $1.1 }
        guard total > bytes else { return }
        let dates = Dictionary(uniqueKeysWithValues:player.library.tracks.map { ($0.id.uuidString,$0.history.map(\.date).max() ?? $0.added) })
        let items = paths.sorted { (dates[$0.0.deletingLastPathComponent().lastPathComponent] ?? .distantPast) <
                                    (dates[$1.0.deletingLastPathComponent().lastPathComponent] ?? .distantPast) }
        for (path,size) in items where total > bytes {
            let id = path.deletingLastPathComponent().lastPathComponent
            guard id != player.current?.id.uuidString, dates[id] != nil else { continue }
            do {
                try FileManager.default.removeItem(at:path)
                total -= size
            } catch { player.message = error.localizedDescription }
        }
    }

    static func cleanAbandoned() async {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at:PackageFiles.staging,includingPropertiesForKeys:nil)) ?? []
        for dir in dirs where UUID(uuidString:dir.lastPathComponent) != nil {
            if let date = try? dir.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
               date.timeIntervalSinceNow < -86400 { try? fm.removeItem(at:dir) }
        }
    }
}

struct SpaceView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(ImportModel.self) private var imports
    @State private var stats = StorageStats()
    @AppStorage("pcmLimit") private var limit = 0
    @State private var confirm = false
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
    var body: some View {
        let tracks = player.library.tracks
        let groups = Dictionary(grouping:tracks,by:\.contentDigest)
        List {
            Section("本地数据 · " + size(stats.total)) {
                ForEach(StorageCategory.allCases,id:\.self) { item in
                    LabeledContent(item.rawValue,value:size(stats.sizes[item] ?? 0))
                }
            }
            Section {
                Picker("解码缓存上限",selection:$limit) {
                    Text("不限").tag(0)
                    ForEach([256,512,1024,2048,4096],id:\.self) { n in Text("\(n) MiB").tag(n) }
                }
                Button("清理解码缓存") { confirm = true }
                Button("清理网络缓存") { Task { await PublicCatalog.shared.clear(); await refresh() } }
                Button("释放封面内存缓存") { player.library.artwork.purge() }
                Button("清理超过一天的导入临时文件") { Task { await StorageStats.cleanAbandoned(); await refresh() } }
                    .disabled(imports.running)
            } footer: { Text("按最近播放顺序保留解码缓存，当前曲目受保护。重播时可重新生成。仅统计活动库与应用内临时归档，不含导出到外部的备份。数据库含内嵌歌词，内存缓存不计入磁盘总量。") }
            Section("内容重复") {
                let copies = tracks.filter { (groups[$0.contentDigest]?.count ?? 0) > 1 }
                if copies.isEmpty { Text("未发现相同音频") }
                ForEach(copies) { song in row(song) }
            }
            Section("大文件 · 前 30 首") {
                ForEach(tracks.sorted { $0.bytes > $1.bytes }.prefix(30)) { song in row(song) }
            }
        }.navigationTitle("存储空间").task { await refresh() }
        .onChange(of:limit) { _,n in
            if n > 0 { Task { await StorageStats.trim(player,bytes:Int64(n)*1048576); await refresh() } }
        }
        .confirmationDialog("清除当前歌曲以外的解码缓存？",isPresented:$confirm) {
            Button("清除",role:.destructive) { Task { await StorageStats.trim(player,bytes:0); await refresh() } }
        }
    }
    private func row(_ song: Track) -> some View {
        Button { player.play([song],at:0) } label: { LabeledContent(song.title,value:size(song.bytes)) }
    }
    private func refresh() async { stats = await StorageStats.scan(player.library.files) }
}
