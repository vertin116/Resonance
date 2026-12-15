import SwiftUI

struct SettingsView: View {
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system

    var body: some View {
        Form {
            Section("显示") {
                Picker("外观", selection: $appearance) {
                    ForEach(Appearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            }
            Section {
                NavigationLink { SoundCenter() } label: { Label("音效中心",systemImage:"slider.horizontal.3") }
                    .accessibilityIdentifier("sound-center")
            }
            Section("音乐库") {
                NavigationLink("歌词动画") { AnimationSettings() }.accessibilityIdentifier("animation-settings")
                NavigationLink("歌词与联网") { LyricsSettings() }.accessibilityIdentifier("lyric-settings")
                NavigationLink("批量补全") { BatchView() }.accessibilityIdentifier("batch")
                NavigationLink { ScanView(single: nil) } label: {
                    Label("重新扫描音乐信息", systemImage: "arrow.clockwise")
                }.accessibilityIdentifier("scan-library")
            }
            Section("数据管理") {
                NavigationLink("Wi-Fi 传歌") { TransferView() }.accessibilityIdentifier("transfer")
                NavigationLink("批量导入与重复处理") { ImportDesk() }.accessibilityIdentifier("import-desk")
                NavigationLink("智能歌单与筛选") { SmartLibrary() }.accessibilityIdentifier("smart")
                NavigationLink("存储空间") { SpaceView() }.accessibilityIdentifier("space")
                NavigationLink("备份与恢复") { BackupView() }.accessibilityIdentifier("backup")
            }
            Section("关于共鸣") {
                LabeledContent("版本", value: Bundle.main.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString"
                ) as? String ?? "未知")
                NavigationLink("开源许可") {
                    List {
                        if let url = Bundle.main.url(forResource: "CodecLicenses", withExtension: "txt"),
                           let terms = try? String(contentsOf: url, encoding: .utf8) {
                            Text(terms).font(.footnote).textSelection(.enabled)
                        }
                        if let url = Bundle.main.url(forResource:"ZIPLicense",withExtension:"txt"),
                           let text = try? String(contentsOf:url,encoding:.utf8) { Text(text).font(.footnote) }
                        if let url = Bundle.main.url(forResource: "ResonanceLicense", withExtension: "txt"),
                           let terms = try? String(contentsOf: url, encoding: .utf8) {
                            Text(terms).font(.footnote).textSelection(.enabled)
                        }
                    }
                    .navigationTitle("开源许可")
                }
            }
        }
        .navigationTitle("设置")
    }
}
