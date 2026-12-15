import SwiftUI

struct SearchField: ViewModifier {
    let enabled: Bool
    @Binding var query: String

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                               prompt: "歌曲、歌手或专辑")
        } else { content }
    }
}

struct FavoritesView: View {
    @Environment(PlaybackCoordinator.self) private var player
    var body: some View {
        let library = player.library
        let songs = library.tracks.filter { library.liked.contains($0.id) }
        List {
            if songs.isEmpty {
                ContentUnavailableView("暂无收藏", systemImage: "heart", description: Text("轻点播放器中的爱心，或长按歌曲收藏。"))
            } else {
                Button("随机播放", systemImage: "shuffle") { player.playList(songs, shuffled: true) }
                TrackRows(tracks: songs)
            }
        }.listStyle(.plain).navigationTitle("我的收藏")
    }
}

struct CategoryView: View {
    let songs: [Track]
    let title: String
    let artist: Bool
    @Environment(PlaybackCoordinator.self) private var player

    var body: some View {
        let valid = songs.filter { $0.modelContext != nil }
        List {
            if let first = valid.first {
                VStack(spacing: 14) {
                    if artist { Cover(track: first, size: 144).clipShape(Circle()) }
                    else { Cover(track: first, size: 184) }
                    Text(artist ? "\(Set(valid.map(\.record)).count) 张专辑 · \(valid.count) 首歌"
                         : "\(first.performer) · \(valid.count) 首歌").foregroundStyle(.secondary)
                    HStack {
                        Button("播放全部", systemImage: "play.fill") { player.playList(valid, shuffled: false) }
                            .buttonStyle(.borderedProminent)
                        Button("随机播放", systemImage: "shuffle") { player.playList(valid, shuffled: true) }
                            .buttonStyle(.bordered)
                    }.controlSize(.large)
                }.frame(maxWidth: .infinity).listRowSeparator(.hidden)
                TrackRows(tracks: valid)
            }
        }.listStyle(.plain).navigationTitle(title)
    }
}

struct PlaylistActions: View {
    let track: Track
    @Environment(PlaybackCoordinator.self) private var player

    var body: some View {
        Menu {
            ForEach(player.library.playlists) { list in
                Button(list.name) {
                    do { try player.library.append([track], to: list) }
                    catch { player.message = error.localizedDescription }
                }.disabled(list.entries.contains { $0.track?.id == track.id })
            }
            Button("新建同名歌单", systemImage: "plus") {
                do {
                    let list = try player.library.create(track.title)
                    try player.library.append([track], to: list)
                } catch { player.message = error.localizedDescription }
            }
        } label: { Label("添加至歌单", systemImage: "text.badge.plus") }
    }
}
