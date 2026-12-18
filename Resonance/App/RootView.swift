import SwiftUI
import UniformTypeIdentifiers

enum AppTab: Hashable { case home, library, search, settings }

struct RootView: View {
    @Namespace private var transition
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("defaultStage") private var layout = StageLayout.last
    @State private var selection: AppTab = .home
    @Environment(PlaybackCoordinator.self) private var player
    @State private var imports = ImportModel()

    var body: some View {
        @Bindable var model = imports
        @Bindable var playback = player
        TabView(selection: $selection) {
            Tab("首页", systemImage: "house", value: AppTab.home) {
                NavigationStack { HomeView { selection = .library } }
                    .safeAreaInset(edge: .bottom, spacing: 0) { mini(.home) }
            }
            Tab("音乐库", systemImage: "music.note.list", value: AppTab.library) {
                NavigationStack { LibraryView() }
                    .safeAreaInset(edge: .bottom, spacing: 0) { mini(.library) }
            }
            Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search) {
                NavigationStack { LibraryView(searchOnly: true) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { mini(.search) }
            }
            Tab("设置", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack { SettingsView() }
                    .safeAreaInset(edge: .bottom, spacing: 0) { mini(.settings) }
            }
        }
        .onChange(of: player.expanded) { _, open in
            if open { layout.apply() }
        }
        .environment(imports)
        .task { imports.restore(player.library) }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)) { _ in
            imports.memoryWarning()
            player.library.artwork.purge()
            Task { await PublicCatalog.shared.clear() }
        }
        .fileImporter(isPresented: $model.picking, allowedContentTypes: [.audio,.plainText,.xml,.folder,.zip,.image] +
            (["flac", "alac", "aac", "m4a", "aiff", "ogg", "oga", "opus","lrc","elrc","ttml"] + Array(PackageFiles.proprietary)).compactMap { UTType(filenameExtension: $0) },
            allowsMultipleSelection: true) { result in
                do { imports.start(try result.get(), into: player.library) }
                catch { imports.replaceConfirmed = false; imports.policy = .skip; imports.report = error.localizedDescription }
            }
        .alert("导入结果", isPresented: Binding(get: { imports.report != nil },
                                              set: { if !$0 { imports.report = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(imports.report ?? "") }
        .fullScreenCover(isPresented: $playback.expanded) {
            if let track = player.current {
                if reduced { PlayerView(track: track) }
                else {
                    PlayerView(track: track)
                        .navigationTransition(.zoom(sourceID: selection, in: transition))
                }
            }
        }
        .alert("音乐库", isPresented: Binding(get: { player.message != nil }, set: { if !$0 { player.message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(player.message ?? "") }
    }
    private func mini(_ tab: AppTab) -> some View {
        MiniPlayer().matchedTransitionSource(id: tab, in: transition)
    }
}
