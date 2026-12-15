import SwiftUI
import PhotosUI

struct PlaylistsView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @State private var name = ""
    @State private var creating = false
    @State private var removing: Playlist?
    @State private var renaming: Playlist?

    var body: some View {
        let db = player.library
        List {
            Button("新建歌单", systemImage: "plus.circle") {
                name = ""
                creating = true
            }.frame(minHeight: 44)
            ForEach(db.playlists) { list in
                NavigationLink {
                    PlaylistView(list: list)
                } label: {
                    HStack(spacing: 14) {
                        PlaylistCover(list: list, size: 66)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(list.name).font(.headline)
                            Text("\(list.entries.count) 首歌曲").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("playlist-" + list.name)
                .contextMenu {
                    Button("重命名", systemImage: "pencil") { name = list.name; renaming = list }
                    Button("删除歌单", systemImage: "trash", role: .destructive) { removing = list }
                }
            }
        }.listStyle(.plain).navigationTitle("歌单")
        .alert("新建歌单", isPresented: $creating) {
            TextField("歌单名称", text: $name)
            Button("创建") { attempt { try db.create(trimmed) } }.disabled(trimmed.isEmpty)
            Button("取消", role: .cancel) {}
        }
        .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { list in
            TextField("歌单名称", text: $name)
            Button("保存") { attempt { try db.rename(list, trimmed) } }.disabled(trimmed.isEmpty)
            Button("取消", role: .cancel) {}
        }
        .alert("删除歌单？歌曲仍保留在音乐库中。", isPresented: Binding(get: { removing != nil },
            set: { if !$0 { removing = nil } }), presenting: removing) { list in
            Button("删除", role: .destructive) { attempt { try db.removeList(list) } }
            Button("取消", role: .cancel) {}
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { player.message = error.localizedDescription }
    }
}

private struct PlaylistCover: View {
    @Environment(PlaybackCoordinator.self) private var player
    let list: Playlist
    let size: CGFloat
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else if let first = list.songs.first { Cover(track: first, size: size) }
            else {
                ZStack {
                    Color.accentColor.opacity(0.13)
                    Image(systemName: "music.note.list").font(.title).foregroundStyle(Color.accentColor)
                }
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 9))
        .onAppear { image = UIImage(contentsOfFile: player.library.coverURL(list).path) }
    }
}

struct PlaylistView: View {
    let list: Playlist
    @Environment(PlaybackCoordinator.self) private var player
    @State private var adding = false
    @State private var photo: PhotosPickerItem?
    @State private var choosingCover = false
    @State private var revision = UUID()

    var body: some View {
        let db = player.library
        let songs = list.songs
        List {
            VStack(spacing: 16) {
                Button { choosingCover = true } label: {
                    PlaylistCover(list: list, size: 164).id(revision)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill").foregroundStyle(.white).padding(9)
                                .background(.black.opacity(0.55), in: Circle()).padding(6)
                        }
                }.buttonStyle(.plain).accessibilityLabel("更换封面")
                    .photosPicker(isPresented: $choosingCover, selection: $photo, matching: .images)
                HStack(spacing: 12) {
                    Button { player.playList(songs, shuffled: false) } label: {
                        Label("播放全部", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                    Button { player.playList(songs, shuffled: true) } label: {
                        Label("随机播放", systemImage: "shuffle").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered)
                }.disabled(songs.isEmpty).controlSize(.large)
            }.frame(maxWidth: .infinity).listRowSeparator(.hidden)
            Button("添加歌曲", systemImage: "plus") { adding = true }.frame(minHeight: 44)
            ForEach(list.ordered) { item in
                if let track = item.track {
                    Button {
                        if let index = songs.firstIndex(where: { $0.id == track.id }) {
                            player.play(songs, at: index)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Cover(track: track, size: 46)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title).lineLimit(2)
                                Text(track.performer).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(clockText(track.duration)).font(.caption.monospacedDigit())
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.onDelete { offsets in
                do { try db.removeSongs(offsets, from: list) }
                catch { player.message = error.localizedDescription }
            }.onMove { offsets, destination in
                var items = list.ordered
                items.move(fromOffsets: offsets, toOffset: destination)
                do { try db.reorder(items) } catch { player.message = error.localizedDescription }
            }
        }.navigationTitle(list.name).listStyle(.plain)
            .toolbar { EditButton() }
            .sheet(isPresented: $adding) { SongPicker(list: list) }
            .task(id: photo) {
                guard let photo else { return }
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else { return }
                    let url = db.coverURL(list)
                    try Task.checkCancellation()
                    try await PlaylistArt.store(data, url: url)
                    revision = UUID()
                } catch is CancellationError {} catch { player.message = "封面保存失败" }
            }
    }
}

private enum PlaylistArt {
    static func store(_ data: Data, url: URL) async throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard AudioTags.thumbnail(data, at: tmp) else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        try Data(contentsOf: tmp).write(to: url, options: .atomic)
    }
}

private struct SongPicker: View {
    let list: Playlist
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<UUID>()
    var body: some View {
        let existing = Set(list.songs.map(\.id))
        let available = player.library.tracks.filter { !existing.contains($0.id) }
        NavigationStack {
            List(available, selection: $selected) { song in
                HStack {
                    Cover(track: song, size: 44)
                    Text(song.title)
                }.tag(song.id)
            }
            .environment(\.editMode, .constant(.active))
            .overlay { if available.isEmpty { Text("没有可添加的歌曲").foregroundStyle(.secondary) } }
            .navigationTitle("添加歌曲")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加 \(selected.count)") {
                        do { try player.library.append(available.filter { selected.contains($0.id) }, to: list) }
                        catch { player.message = error.localizedDescription }
                        dismiss()
                    }.disabled(selected.isEmpty)
                }
            }
        }
    }
}
