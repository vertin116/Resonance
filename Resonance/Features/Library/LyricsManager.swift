import SwiftUI
import UniformTypeIdentifiers

struct LyricExport: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = try LyricsParser.decode(configuration.file.regularFileContents ?? Data())
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct LyricsManager: View {
    let song: Track
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var book = LyricsBook()
    @State private var picking = false
    @State private var export = false
    @State private var output = LyricExport("")
    @State private var suffix = "lrc"
    @State private var editor: LyricVersion?
    @State private var errorText: String?
    @State private var online = false
    @State private var deleting: LyricVersion?
    private var repo: LyricsRepository { player.library.lyrics }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let version = book.active, let doc = try? version.document(), doc.timed {
                        NavigationLink {
                            SyncPanel(song:song,version:version,source:doc,
                                      initial:book.calibrations?[Calibration.key(version,song:song.id)] ?? Calibration())
                        } label: { Label("歌词同步校准",systemImage:"metronome") }
                        .accessibilityIdentifier("sync-panel")
                    }
                    Button("从文件导入歌词", systemImage: "folder") { picking = true }
                        .accessibilityIdentifier("choose-local")
                    Button("粘贴或新建歌词", systemImage: "pencil") {
                        editor = LyricVersion(name: "新建歌词", source: .edited, raw: "")
                    }.accessibilityIdentifier("new-lyrics")
                    Button("在线匹配歌词", systemImage: "magnifyingglass") { online = true }
                } footer: { Text("支持 TXT、LRC、Enhanced LRC 和 TTML。批量导入时，请同时选择同名音频和歌词。") }
                Section("歌词版本") {
                    ForEach(book.versions) { item in
                        Button {
                            change { $0.choice = item.id }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(item.name).lineLimit(2)
                                    Text(item.source.rawValue).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.id == book.active?.id { Image(systemName: "checkmark") }
                            }
                        }
                        .swipeActions { Button("删除", role: .destructive) { deleting = item } }
                    }
                    if book.hideEmbedded { Button("恢复内嵌歌词") { change { $0.hideEmbedded = false; $0.choice = song.id } } }
                }
                if let item = book.active {
                    Section {
                        Button("编辑歌词与时间偏移") { editor = item }.accessibilityIdentifier("edit-lyrics")
                        Button("导出原文") {
                            output = LyricExport(item.raw)
                            suffix = item.raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") ? "ttml" :
                                ((try? item.document().timed) == true ? "lrc" : "txt")
                            export = true
                        }
                        Button("导出标准 LRC") {
                            perform {
                                let doc = try item.document()
                                guard doc.timed else { throw LyricFailure.invalid }
                                output = LyricExport(doc.lrc)
                                suffix = "lrc"
                                export = true
                            }
                        }.disabled((try? item.document().timed) != true)
                        Button("删除当前版本", role: .destructive) { deleting = item }
                    } footer: { Text("标准 LRC 仅保留行时间、偏移、原文和同时间翻译。原始文件不受影响。") }
                }
            }
            .navigationTitle("管理歌词").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() }.accessibilityIdentifier("close-lyrics") }
            .task(id: repo.revision[song.id]) { perform {} }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
                Task {
                    do {
                        let item = try await LyricsRepository.file(result.get())
                        perform { try repo.add(item, to: song) }
                    } catch { errorText = error.localizedDescription }
                }
            }
            .fileExporter(isPresented: $export, document: output, contentType: UTType(filenameExtension: suffix) ?? .plainText,
                          defaultFilename: "Lyrics." + suffix) { result in
                if case .failure(let error) = result { errorText = error.localizedDescription }
            }
            .sheet(item: $editor) { LyricEditor(song: song, original: $0) }
            .sheet(isPresented: $online) { MatchView(song: song, kind: .lyrics) }
            .alert("删除此歌词版本？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { value in
                Button("删除", role: .destructive) { perform { try repo.remove(value.id, from: song) } }
                Button("取消", role: .cancel) {}
            }
            .alert("歌词", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("好") {}
            } message: { Text(errorText ?? "") }
        }
    }
    private func change(_ action: (inout LyricsBook) -> Void) {
        var next = book
        action(&next)
        perform { try repo.write(next, for: song) }
    }
    private func perform(_ action: () throws -> Void) {
        do { try action(); book = try repo.book(song) }
        catch { errorText = error.localizedDescription }
    }
}

private struct LyricEditor: View {
    let song: Track
    let original: LyricVersion
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var shift = 0.0
    @State private var preview: LyricsDocument?
    @State private var errorText: String?
    @FocusState private var focused: Bool
    private var draft: LyricVersion {
        LyricVersion(name: "编辑 · " + Date().formatted(date: .numeric, time: .standard),
                     source: .edited, raw: text, adjustment: shift)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let preview {
                        LyricReader(doc: preview, currentSong: player.current?.id == song.id)
                            .id(preview.id).frame(height: 300)
                    } else {
                        TextEditor(text: $text).font(.body.monospaced()).frame(minHeight: 240)
                            .focused($focused).autocorrectionDisabled().textInputAutocapitalization(.never)
                    }
                    Button(preview == nil ? "同步预览" : "返回编辑") {
                        focused = false
                        do {
                            if preview == nil { preview = ChineseDisplay.preference.project(try draft.document()) } else { preview = nil }
                            errorText = nil
                        } catch { errorText = error.localizedDescription }
                    }
                    if player.current?.id == song.id {
                        Button(player.engine.wantsPlayback ? "暂停" : "播放") { player.toggle() }
                    } else { Button("播放这首歌") { player.play([song], at: 0) } }
                } footer: { Text("可粘贴全文、增删行或直接修改 [01:23.450] 行时间。保存为新版本，原版本可随时选回。") }
                Section("额外偏移 · 正值提前 \(shift, specifier: "%.1f") 秒") {
                    HStack {
                        ForEach([-0.5,-0.1,0.1,0.5], id: \.self) { delta in
                            Button(String(format: "%+.1f", delta)) { adjust(shift + delta) }
                                .frame(maxWidth: .infinity)
                        }
                    }.buttonStyle(.borderless)
                    Button("重置偏移") { adjust(0) }
                    Button("还原本次编辑") { reset() }
                }
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { reset() }
            .navigationTitle("编辑歌词").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("cancel-lyrics")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do { try player.library.lyrics.add(draft, to: song); dismiss() }
                        catch { errorText = error.localizedDescription }
                    }.disabled(text.isEmpty)
                }
            }
        }
    }
    private func reset() { text = original.raw; shift = original.adjustment; preview = nil; errorText = nil }
    private func adjust(_ value: Double) {
        shift = min(600,max(-600,value))
        if preview != nil { preview = try? draft.document() }
    }
}
