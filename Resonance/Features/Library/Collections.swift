import SwiftUI

struct SearchField: ViewModifier {
    let enabled: Bool
    @Binding var query: String

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                               prompt: "歌曲、歌手、专辑或歌单")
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
                    Text(title).font(ResonanceDesign.title).multilineTextAlignment(.center)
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
        }.listStyle(.plain).navigationTitle(artist ? "歌手" : "专辑").navigationBarTitleDisplayMode(.inline)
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

enum SearchMarks {
    static func title(_ value: String,_ term: String) -> Text {
        var marked = AttributedString(value)
        if !term.isEmpty, let match = marked.range(of:term,options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive]) {
            marked[match].backgroundColor = Color.yellow.opacity(0.32)
        }
        return Text(marked)
    }
    static func history(_ input: String,previous: String) -> String {
        let word = String(input.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))
        guard !word.isEmpty, !word.contains("\n") else { return previous }
        let old = previous.components(separatedBy:"\n").filter { !$0.isEmpty && $0 != word }
        return ([word] + old).prefix(6).joined(separator:"\n")
    }
}

struct AlbumTile: View {
    let song: Track
    let side: CGFloat
    let open: () -> Void
    var body: some View {
        Button(action:open) {
            VStack(alignment:.leading,spacing:5) {
                Cover(track:song,size:side)
                Text(song.record).font(.headline).lineLimit(2)
                Text(song.performer).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width:side,alignment:.leading)
        }.buttonStyle(.plain).accessibilityIdentifier("album-entry")
    }
}

struct SearchGroups: View {
    let songs: [Track]
    let scope: String
    let term: String
    @Environment(PlaybackCoordinator.self) private var player
    private func matches(_ artist: Bool) -> [Track] {
        var seen = Set<UUID?>()
        return songs.filter { track in
            let title = artist ? track.performer : track.record
            return title.localizedStandardContains(term) && seen.insert(artist ? track.artist?.id : track.album?.id).inserted
        }
    }

    var body: some View {
        ForEach([true,false],id:\.self) { artist in
            let name = artist ? "歌手" : "专辑"
            if scope == "全部" || scope == name {
                let groups = matches(artist)
                if !groups.isEmpty {
                    Section(name) {
                        ForEach(groups.prefix(scope == "全部" ? 3 : groups.count)) { song in
                            let title = artist ? song.performer : song.record
                            NavigationLink {
                                CategoryView(songs:player.library.tracks.filter {
                                    artist ? $0.artist?.id == song.artist?.id : $0.album?.id == song.album?.id
                                },title:title,artist:artist)
                            } label: {
                                HStack {
                                    Cover(track:song,size:42).clipShape(RoundedRectangle(cornerRadius:artist ? 21 : 7))
                                    SearchMarks.title(title,term)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
