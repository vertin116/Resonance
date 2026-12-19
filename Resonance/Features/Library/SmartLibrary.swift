import SwiftUI

enum SmartField: String, Codable, CaseIterable {
    case title = "歌曲", performer = "歌手", record = "专辑", artist = "专辑歌手", genre = "流派", codec = "编码"
    case added = "近几天添加", plays = "至少播放次数", recent = "近几天播放", old = "超过几天未播放"
    case rate = "最低采样率 Hz", depth = "最低位深", size = "最小体积 MB"
    case lossless = "无损音乐", liked = "我的最爱", unliked = "未收藏", never = "尚未播放"
    case noLyrics = "缺少歌词", noCover = "缺少封面", noTranslation = "缺少译文"
    case hasLyrics = "有歌词", hasCover = "有封面", hasTranslation = "有译文"
    var input: Bool {
        [.title,.performer,.record,.artist,.genre,.codec,.added,.plays,.recent,.old,.rate,.depth,.size].contains(self)
    }
}

struct SmartCondition: Identifiable, Codable {
    var id = UUID()
    var field: SmartField
    var value = ""
    @MainActor func accepts(_ song: Track, db: LibraryRepository, lyrics: Int, now: Date) -> Bool {
        let n = Double(value) ?? 0
        let cutoff = now.addingTimeInterval(-86400 * n)
        let latest = song.history.map(\.date).max()
        func contains(_ text: String) -> Bool { value.isEmpty || text.localizedCaseInsensitiveContains(value) }
        switch field {
        case .title: return contains(song.title)
        case .performer: return contains(song.performer)
        case .record: return contains(song.record)
        case .artist: return contains(db.values(song).albumArtist)
        case .genre: return contains(db.values(song).genre)
        case .codec: return contains(song.codec ?? "")
        case .added: return song.added >= cutoff
        case .plays: return Double(song.history.count) >= n
        case .recent: return (latest ?? .distantPast) >= cutoff
        case .old: return (latest ?? song.added) <= cutoff
        case .rate: return (song.sampleRate ?? 0) >= n
        case .depth: return Double(song.bitDepth ?? 0) >= n
        case .size: return Double(song.bytes) >= n*1048576
        case .lossless: return ["FLAC","PCM","ALAC"].contains(song.codec ?? "")
        case .liked: return db.liked.contains(song.id)
        case .unliked: return !db.liked.contains(song.id)
        case .never: return song.history.isEmpty
        case .noLyrics: return lyrics == 0
        case .hasLyrics: return lyrics > 0
        case .noTranslation: return lyrics == 1
        case .hasTranslation: return lyrics == 2
        case .noCover: return db.artKey(song).url == nil
        case .hasCover: return db.artKey(song).url != nil
        }
    }
}

struct SmartList: Codable, Identifiable {
    var id = UUID()
    var name: String
    var rules: [SmartCondition]
    var any = false
    static let presets: [SmartList] = {
        let data: [(String,SmartField,String)] = [
            ("最近添加",.added,"30"),("最近播放",.recent,"30"),("最常播放",.plays,"1"),
            ("我的最爱",.liked,""),("尚未播放",.never,""),("无损音乐",.lossless,""),
            ("高采样率音乐",.rate,"88200"),("缺少歌词",.noLyrics,""),("缺少封面",.noCover,""),
            ("缺少译文",.noTranslation,""),("长期未播放",.old,"90")]
        return data.map { SmartList(name:$0.0,rules:[SmartCondition(field:$0.1,value:$0.2)]) }
    }()

    @MainActor func songs(_ db: LibraryRepository, status: [UUID:Int]) -> [Track] {
        let now = Date()
        let result = db.tracks.filter { song in
            let matches = rules.map { $0.accepts(song,db:db,lyrics:status[song.id] ?? -1,now:now) }
            return any ? matches.contains(true) : !matches.contains(false)
        }
        if rules.first?.field == .plays { return result.sorted { $0.history.count > $1.history.count } }
        if rules.first?.field == .recent {
            return result.sorted { ($0.history.map(\.date).max() ?? .distantPast) > ($1.history.map(\.date).max() ?? .distantPast) }
        }
        return result
    }
}

struct SmartLibrary: View {
    @Environment(PlaybackCoordinator.self) private var player
    @AppStorage("smartLists") private var saved = Data()
    @AppStorage("lyTarget") private var target = "zh-Hans"
    @State private var filter = SmartList(name:"全部歌曲",rules:[])
    @State private var status = [UUID:Int]()
    @State private var editing = false
    @State private var selected = Set<UUID>()
    @State private var selecting = false
    @State private var confirmDelete = false
    @State private var batchEdit = false
    @State private var update = ""
    @State private var field = 4
    @State private var showBatch = false
    @State private var error: String?
    private var db: LibraryRepository { player.library }
    private var custom: [SmartList] { (try? JSONDecoder().decode([SmartList].self,from:saved)) ?? [] }

    private var statusKeys: [UUID] { db.tracks.map { db.lyrics.revision[$0.id] ?? $0.id } }

    var body: some View {
        let songs = filter.songs(db,status:status)
        let chosen = songs.filter { selected.contains($0.id) }
        List {
            Section {
                Menu {
                    Button("全部歌曲") { filter = SmartList(name:"全部歌曲",rules:[]) }
                    ForEach(SmartList.presets + custom) { list in Button(list.name) { filter = list } }
                } label: { Label(filter.name,systemImage:"line.3.horizontal.decrease.circle") }
                Button("组合筛选或保存歌单") { editing = true }
                if custom.contains(where:{ $0.id == filter.id }) {
                    Button("移除此规则",role:.destructive) {
                        saved = (try? JSONEncoder().encode(custom.filter { $0.id != filter.id })) ?? saved
                        filter = SmartList(name:"全部歌曲",rules:[])
                    }
                }
                if db.scanner.task != nil { ProgressView("重新扫描中") }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            Section("\(songs.count) 首") {
                ForEach(Array(songs.enumerated()),id:\.element.id) { i,song in
                    Button {
                        if !selecting { player.play(songs,at:i) }
                        else if !selected.insert(song.id).inserted { selected.remove(song.id) }
                    } label: {
                        HStack {
                            if selecting { Image(systemName:selected.contains(song.id) ? "checkmark.circle.fill" : "circle") }
                            VStack(alignment:.leading) {
                                Text(song.title).font(.headline)
                                Text("\(song.performer) · \(song.codec ?? "未知") · \(song.history.count) 次 · \(ByteCountFormatter.string(fromByteCount:song.bytes,countStyle:.file))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("智能歌单")
        .toolbar {
            Button(selecting ? "完成" : "多选") { selecting.toggle(); selected.removeAll() }
        }
        .safeAreaInset(edge:.bottom) {
            if selecting {
                HStack {
                    Button("全选") { selected = Set(songs.map(\.id)) }
                    Spacer()
                    actions(chosen).disabled(chosen.isEmpty)
                }.padding().background(.regularMaterial)
            }
        }
        .onChange(of:filter.id) { _,_ in selected.removeAll() }
        .task(id:statusKeys) { await refreshStatus() }
        .sheet(isPresented:$editing) {
            RuleEditor(draft:filter) { result, persist in
                filter = result
                if persist { saved = (try? JSONEncoder().encode(custom + [result])) ?? saved }
            }
        }
        .sheet(isPresented:$showBatch) { NavigationStack { BatchView() } }
        .alert("从应用移除 \(chosen.count) 首歌曲及其本地数据？",isPresented:$confirmDelete) {
            Button("删除",role:.destructive) { for song in chosen { player.delete(song) }; selected.removeAll() }
            Button("取消",role:.cancel) {}
        }
        .alert("覆盖 \(chosen.count) 首歌曲的" + (field == 4 ? "流派" : "专辑歌手") + "？",isPresented:$batchEdit) {
            TextField("新值",text:$update)
            Button("确认修改",role:.destructive) {
                perform {
                    for song in chosen {
                        var fields = db.values(song)
                        fields[keyPath:SongFields.keys[field]] = update
                        try db.edit(song,fields:fields)
                    }
                }
            }.disabled(update.isEmpty)
            Button("取消",role:.cancel) {}
        }
    }

    private func refreshStatus() async {
            var snapshot = [UUID:Int]()
            for song in db.tracks {
                if Task.isCancelled { return }
                guard let book = try? db.lyrics.book(song) else { continue }
                guard let version = book.active else { snapshot[song.id] = 0; continue }
                let key = TranslationKey(song:song.id,version:version,target:target)
                let original = await Task.detached { (try? version.document().lines.contains { !$0.translation.isEmpty }) == true }.value
                let manual = try? await db.lyrics.translations.read(key,manual:true)
                let machine = try? await db.lyrics.translations.read(key,manual:false)
                snapshot[song.id] = original || manual?.lines.isEmpty == false || machine?.lines.isEmpty == false ? 2 : 1
            }
            if !Task.isCancelled { status = snapshot }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action(); error = nil } catch { self.error = error.localizedDescription }
    }

    private func actions(_ chosen: [Track]) -> some View {
        Menu("管理 \(chosen.count) 首") {
            Menu("加入歌单") {
                ForEach(db.playlists) { list in Button(list.name) { perform { try db.append(chosen,to:list) } } }
            }
            ForEach([true,false],id:\.self) { like in
                Button(like ? "收藏" : "取消收藏") { for song in chosen where db.liked.contains(song.id) != like { player.like(song) } }
            }
            Button("重新扫描") { db.scanner.run(chosen,player:player) }
            Button("补全歌词和封面") { db.batch.scan(chosen,in:db); db.batch.selection = Set(chosen.map { $0.id }); showBatch = true }.disabled(db.batch.task != nil)
            Button("编辑流派") { field = 4; update = ""; batchEdit = true }
            Button("编辑专辑歌手") { field = 3; update = ""; batchEdit = true }
            Button("删除",role:.destructive) { confirmDelete = true }
        }
    }
}

private struct RuleEditor: View {
    @State var draft: SmartList
    let apply: (SmartList,Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("歌单名称",text:$draft.name)
                Toggle("满足任一条件",isOn:$draft.any)
                ForEach($draft.rules) { $rule in
                    Picker("条件",selection:$rule.field) {
                        ForEach(SmartField.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
                    }
                    if rule.field.input { TextField("关键词或数值",text:$rule.value) }
                }.onDelete { draft.rules.remove(atOffsets:$0) }
                Button("添加条件") { draft.rules.append(SmartCondition(field:.performer)) }
                Button("仅筛选") { draft.id = UUID(); apply(draft,false); dismiss() }
                Button("另存为智能歌单") { draft.id = UUID(); apply(draft,true); dismiss() }
                    .disabled(draft.name.isEmpty || draft.rules.isEmpty)
            }.navigationTitle("组合规则").toolbar { Button("取消") { dismiss() } }
        }
    }
}
