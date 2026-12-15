import SwiftUI

enum AccentChoice: String, CaseIterable {
    case jade = "翡翠绿", violet = "共鸣紫", blue = "星海蓝", amber = "琥珀橙", rose = "玫瑰红", graphite = "石墨灰", custom = "自选"
    var hue: Double {
        switch self {
        case .jade: 0.475
        case .violet: 0.735
        case .blue: 0.59
        case .amber: 0.085
        case .rose: 0.956
        case .graphite, .custom: 0
        }
    }
    func tint(hue customHue: Double, dark: Bool) -> Color {
        Color(hue:self == .custom ? customHue : hue, saturation:self == .graphite ? 0.08 : (dark ? 0.51 : 0.85),
              brightness:dark ? 0.99 : 0.51)
    }
}

struct LibraryTheme: ViewModifier {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage("accentChoice") private var choice = AccentChoice.jade
    @AppStorage("customHue") private var hue = 0.58
    @State private var artHue = AccentChoice.jade.hue

    func body(content: Content) -> some View {
        let adaptive = appearance == .artwork
        let key: ArtworkKey? = adaptive ? player.current.map { player.library.artKey($0) } : nil
        let tint = (adaptive ? AccentChoice.custom : choice).tint(hue:adaptive ? artHue : hue, dark:scheme == .dark)
        content
            .tint(contrast == .increased ? Color.primary : tint)
            .animation(reduced ? nil : ResonanceDesign.change, value: choice)
            .task(id:key) {
                let palette = await PaletteCache.shared.palette(key)
                guard !Task.isCancelled else { return }
                var h: CGFloat = 0
                _ = UIColor(palette.accent).getHue(&h, saturation:nil, brightness:nil, alpha:nil)
                let newHue = Double(h)
                withAnimation(reduced ? nil : ResonanceDesign.change) { artHue = newHue }
            }
    }
}

struct ThemeSettings: View {
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage("accentChoice") private var choice = AccentChoice.jade
    @AppStorage("customHue") private var hue = 0.58
    @AppStorage("defaultStage") private var layout = StageLayout.last
    @AppStorage("backdropMode") private var mode = BackdropMode.flow
    @AppStorage("centerLyrics") private var centered = false
    @AppStorage("lyBackground") private var moving = true
    @AppStorage("saveSearch") private var save = false
    @AppStorage("recentQueries") private var recent = ""
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Form {
            Section("外观") {
                ForEach(Appearance.allCases) { item in
                    Button {
                        appearance = item
                    } label: {
                        HStack {
                            Text(item.title).foregroundStyle(.primary)
                            Spacer()
                            if item == appearance { Image(systemName:"checkmark").foregroundStyle(.tint) }
                        }.contentShape(Rectangle()).frame(minHeight:32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == appearance ? .isSelected : [])
                    .accessibilityIdentifier("theme-" + item.rawValue)
                }
            }
            Section {
                Picker("强调色",selection:$choice) {
                    ForEach(AccentChoice.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.disabled(appearance == .artwork)
                if choice == .custom && appearance != .artwork {
                    Slider(value:$hue,in:0...1).accessibilityLabel("自选色相")
                        .tint(choice.tint(hue:hue,dark:scheme == .dark))
                }
            } footer: { Text("封面自适应取当前专辑的色相。纯黑模式关闭播放器背景取色。") }
            Section("播放器") {
                Picker("默认布局",selection:$layout) {
                    ForEach(StageLayout.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Picker("背景",selection:$mode) {
                    ForEach(BackdropMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.disabled(appearance == .black)
                if mode == .flow { Toggle("允许背景流动",isOn:$moving) }
                Toggle("歌词居中",isOn:$centered)
            }
            Section("搜索隐私") {
                Toggle("在本机保留最近搜索",isOn:$save)
                    .onChange(of:save) { _,value in if !value { recent = "" } }
                if !recent.isEmpty { Button("清空搜索记录") { recent = "" } }
            }
            Button("恢复外观与布局默认值") {
                appearance = .system
                choice = .jade
                hue = 0.58
                layout = .last
                mode = .flow
                moving = true
                centered = false
                StageLayout.cover.apply()
            }
        }.navigationTitle("外观与播放器").navigationBarTitleDisplayMode(.inline)
    }
}
