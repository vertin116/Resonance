import SwiftUI
import UniformTypeIdentifiers

enum AppTab: Hashable { case home, library, search, settings }

struct RootView: View {
    @Namespace private var transition
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("defaultStage") private var layout = StageLayout.last
    @State private var selection: AppTab = .home
    @State private var roots = [AppTab:Int]()

    private func select(_ tab:AppTab) {
        // The app still has destination-based links, which are not in NavigationPath.
        roots[tab,default:0] += 1
        selection = tab
    }

    private func page<Content: View>(_ tab:AppTab,@ViewBuilder content:() -> Content) -> some View {
        VStack(spacing:0) {
            NavigationStack { content() }.id(roots[tab,default:0])
                .frame(maxWidth:.infinity,maxHeight:.infinity)
            if player.current != nil {
                mini(tab)
                    .background(Color(uiColor:.systemBackground).ignoresSafeArea(.container,edges:.bottom))
            }
        }
        .toolbarBackground(.visible,for:.tabBar)
    }
    @Environment(PlaybackCoordinator.self) private var player
    @State private var imports = ImportModel()

    var body: some View {
        @Bindable var model = imports
        @Bindable var playback = player
        TabView(selection: Binding(get:{ selection },set:{ select($0) })) {
            Tab("首页", systemImage: "house", value: AppTab.home) {
                page(.home) { HomeView { select(.library) } }
            }
            Tab("音乐库", systemImage: "music.note.list", value: AppTab.library) {
                page(.library) { LibraryView() }
            }
            Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search) {
                page(.search) { LibraryView(searchOnly: true) }
            }
            Tab("设置", systemImage: "gearshape", value: AppTab.settings) {
                page(.settings) { SettingsView() }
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
