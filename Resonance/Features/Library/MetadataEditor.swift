import SwiftUI
import PhotosUI

struct MetadataEditor: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    let song: Track
    @State private var draft: SongFields
    @State private var photo: PhotosPickerItem?
    @State private var picking = false
    @State private var restoring = false
    @State private var jpeg: Data?
    @State private var busy = false
    @State private var errorText: String?

    init(_ song: Track, library: LibraryRepository) {
        self.song = song
        _draft = State(initialValue: library.values(song))
    }

    var body: some View {
        NavigationStack {
            Form {
                artwork
                Section {
                    field("歌曲", $draft.title)
                    field("歌手", $draft.artist)
                    field("专辑", $draft.album)
                    field("专辑歌手", $draft.albumArtist)
                    field("年份", $draft.year).keyboardType(.numberPad)
                    field("流派", $draft.genre)
                } footer: {
                    Text("只修改共鸣音乐库，不改写音频文件。年份可留空或输入四位数字。")
                }
                suggestions
                if let errorText { Text(errorText).foregroundStyle(.red) }
                Button("恢复原始信息", role: .destructive) {
                    draft = player.library.values(song, original: true)
                    restoring = true
                    jpeg = nil
                    errorText = nil
                }.disabled(busy)
            }
            .navigationTitle("编辑歌曲信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("cancel-edit")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try player.library.edit(song, fields: draft, jpeg: jpeg, restore: restoring)
                            player.publish()
                            dismiss()
                        } catch { errorText = error.localizedDescription }
                    }.disabled(busy || !draft.valid).accessibilityIdentifier("save-edit")
                }
            }
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField("未填写", text: text).multilineTextAlignment(.trailing).accessibilityLabel(label)
        }
    }

    @ViewBuilder private var suggestions: some View {
        let profile = player.library.profiles[song.id]
        let hints = FilenameHints.options(profile?.stem ?? song.title)
        if !hints.isEmpty && (profile?.taggedTitle != true || profile?.taggedArtist != true) {
            Section("从文件名推测 · 点选填入缺失项") {
                ForEach(hints.indices, id: \.self) { i in
                    let hint = hints[i]
                    Button(hint.0 + (hint.1.isEmpty ? "" : " · " + hint.1)) {
                        if profile?.taggedTitle != true { draft.title = hint.0 }
                        if !hint.1.isEmpty && profile?.taggedArtist != true { draft.artist = hint.1 }
                    }
                }
            }
        }
    }

    private var artwork: some View {
        HStack(spacing: 18) {
            if let jpeg, let image = UIImage(data: jpeg) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if restoring {
                Label("原始封面", systemImage: "arrow.uturn.backward").font(.caption)
            } else { Cover(track: song, size: 96) }
            VStack(alignment: .leading, spacing: 16) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("从照片选择", systemImage: "photo")
                }
                Button("从文件选择", systemImage: "folder") { picking = true }
            }.buttonStyle(.borderless).disabled(busy)
            if busy { ProgressView() }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
            load { try await Self.read(result.get()) }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            load {
                guard let bytes = try await item.loadTransferable(type: Data.self) else { throw MusicError.invalid }
                return bytes
            }
        }
    }

    nonisolated private static func read(_ url: URL) async throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: 20 * 1024 * 1024 + 1) ?? Data()
    }

    private func load(_ bytes: @escaping @MainActor () async throws -> Data) {
        busy = true
        Task { @MainActor in
            defer { busy = false; photo = nil }
            do {
                let data = try await bytes()
                jpeg = try await Task.detached {
                    let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
                    defer { try? FileManager.default.removeItem(at: file) }
                    guard AudioTags.thumbnail(data, at: file) else { throw MusicError.invalid }
                    return try Data(contentsOf: file)
                }.value
                errorText = nil
            } catch { errorText = "无法读取封面，请选择 20 MB 以内的有效图片。" }
        }
    }
}

struct ScanView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    let single: Track?
    @State private var selected = Set<UUID>()
    private var scanner: MetadataScanner { player.library.scanner }

    var body: some View {
        let songs = single.map { [$0] } ?? player.library.tracks
        List {
            Section {
                if let task = scanner.task {
                    ProgressView("正在扫描 \(scanner.completed)/\(scanner.total)",
                                 value: Double(scanner.completed), total: Double(scanner.total))
                    Button("取消扫描", role: .cancel) { task.cancel() }
                } else {
                    Button(single == nil ? "扫描全部 \(songs.count) 首" : "扫描「\(single?.title ?? "")」") {
                        scanner.run(songs, player: player)
                    }.disabled(songs.isEmpty).accessibilityIdentifier("scan-all")
                    if single == nil {
                        Button("扫描所选 \(selected.count) 首") {
                            scanner.run(songs.filter { selected.contains($0.id) }, player: player)
                        }.disabled(selected.isEmpty)
                    }
                }
                if !scanner.report.isEmpty { Text(scanner.report).font(.footnote) }
            } footer: {
                Text("从应用内副本读取标签和封面。保留手动修改、歌词、收藏、歌单和播放历史。取消后已完成的修改仍会保留。")
            }
            if single == nil {
                Section("选择歌曲") {
                    ForEach(songs) { song in
                        Button {
                            if !selected.insert(song.id).inserted { selected.remove(song.id) }
                        } label: {
                            HStack {
                                Cover(track: song, size: 40)
                                VStack(alignment: .leading) {
                                    Text(song.title).lineLimit(1)
                                    Text(song.performer).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: selected.contains(song.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }.buttonStyle(.plain).disabled(scanner.task != nil)
                    }
                }
            }
        }
        .navigationTitle("重新扫描音乐信息")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if single != nil { Button("完成") { dismiss() } } }
    }
}
