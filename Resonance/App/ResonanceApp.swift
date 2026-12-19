import SwiftUI

@main
struct ResonanceApp: App {
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @State private var player: PlaybackCoordinator?
    @State private var failure: String?
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if let player {
                    RootView().modifier(LibraryTheme()).id(ObjectIdentifier(player.library)).environment(player)
                } else if let failure {
                    ContentUnavailableView("无法打开音乐库", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text(failure + " 请检查设备存储空间，保留应用数据并重新启动。"))
                } else {
                    ProgressView().task { await openLibrary() }
                }
            }
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: phase) { _, value in
                if value != .active { player?.save() }
            }
        }
    }

    private func openLibrary() async {
        do {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--test-library") {
                UserDefaults.standard.register(defaults: ["allow-LRCLIB": true,"allow-MusicBrainz": true])
                UserDefaults.standard.removeObject(forKey:"defaultStage")
                UserDefaults.standard.set(false, forKey: "showLyrics")
                if ProcessInfo.processInfo.arguments.contains("--bilingual") {
                    // A launch argument takes precedence over AppStorage writes. Seed a
                    // writable value so the same test can actually hide and restore lyrics.
                    UserDefaults.standard.set(true, forKey: "lyTranslation")
                }
                UserDefaults.standard.set("原生简约",forKey:"lyTheme")
                let key = ProcessInfo.processInfo.environment["TEST_FOLDER"].flatMap(UUID.init(uuidString:)) ?? UUID()
                let dir = URL.temporaryDirectory.appendingPathComponent(key.uuidString)
                let library = try LibraryRepository(directory: dir)
                if library.tracks.isEmpty && !ProcessInfo.processInfo.arguments.contains("--empty-library") { try await DemoLibrary.seed(library, at: dir) }
                appearance = ProcessInfo.processInfo.arguments.contains("--night") ? .dark : .light
                var effects = Effects()
                if ProcessInfo.processInfo.arguments.contains("--sound-demo") || ProcessInfo.processInfo.arguments.contains("--sync-demo") {
                    effects.active = true
                    effects.equalize = true
                    effects.eq = SoundPreset.stock[2].eq
                    effects.mode = .track
                    effects.soft = true
                }
                effects.save()
                player = PlaybackCoordinator(library)
                player?.installSystemControls()
                return
            }
            #endif
            player = try PlaybackCoordinator(LibraryRepository())
        } catch { failure = error.localizedDescription }
        player?.installSystemControls()
    }
}
