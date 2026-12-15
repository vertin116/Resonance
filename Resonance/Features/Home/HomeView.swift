import SwiftUI

struct HomeView: View {
    let openLibrary: () -> Void
    @Environment(PlaybackCoordinator.self) private var player
    private var records: [Track] {
        var seen = Set<UUID>()
        var result = [Track]()
        for song in player.library.tracks {
            if let album = song.album, seen.insert(album.id).inserted { result.append(song) }
            if result.count == 8 { break }
        }
        return result
    }

    var body: some View {
        Group {
            if player.library.tracks.isEmpty {
                ContentUnavailableView {
                    Label("共鸣", systemImage: "waveform.circle")
                        .foregroundStyle(Color.accentColor)
                } description: {
                    Text("从「文件」导入音乐，离线也能听。")
                } actions: {
                    if #available(iOS 26.0, *) { libraryButton.buttonStyle(.glass) }
                    else { libraryButton.buttonStyle(.bordered) }
                }
            } else {
                List {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(records) { song in
                                    Button {
                                        let album = player.library.tracks.filter { $0.album?.id == song.album?.id }
                                        player.playList(album, shuffled: false)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Cover(track: song, size: 155)
                                            Text(song.record).font(.subheadline.weight(.medium)).lineLimit(1)
                                            Text(song.performer).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }.frame(width: 155, alignment: .leading)
                                    }.buttonStyle(.plain)
                                }
                            }.scrollTargetLayout()
                        }.scrollTargetBehavior(.viewAligned).listRowSeparator(.hidden)
                    } header: {
                        HStack {
                            Text("最近专辑").font(.headline).foregroundStyle(.primary)
                            Spacer()
                            libraryButton
                        }.textCase(nil)
                    }
                    if !player.library.recent.isEmpty {
                        Section("最近播放") { TrackRows(tracks: player.library.recent) }
                    }
                    Section("最近添加") { TrackRows(tracks: Array(player.library.tracks.prefix(10))) }
                }.listStyle(.plain)
            }
        }.navigationTitle("首页")
    }

    private var libraryButton: some View {
        Button(action: openLibrary) { Label("打开音乐库", systemImage: "music.note.list") }
            .controlSize(.large)
            .accessibilityIdentifier("open-library")
    }
}
