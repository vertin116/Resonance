import SwiftUI

struct SettingsView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink { ThemeSettings() } label: {
                    Label("外观与播放器",systemImage:"circle.lefthalf.filled")
                }.accessibilityIdentifier("theme-settings")
                NavigationLink { SoundCenter() } label: { Label("音效中心",systemImage:"slider.horizontal.3") }
                    .accessibilityIdentifier("sound-center")
            }
            Section("歌词与联网补全") {
                NavigationLink("歌词动画") { AnimationSettings() }.accessibilityIdentifier("animation-settings")
                NavigationLink("歌词与联网") { LyricsSettings() }.accessibilityIdentifier("lyric-settings")
                NavigationLink("音乐库资源管理") { BatchView() }.accessibilityIdentifier("batch")
            }
            Section("音乐库") {
                NavigationLink("智能歌单与筛选") { SmartLibrary() }.accessibilityIdentifier("smart")
                NavigationLink { ScanView(single: nil) } label: {
                    Label("重新扫描音乐信息", systemImage: "arrow.clockwise")
                }.accessibilityIdentifier("scan-library")
            }
            Section("导入与无线传歌") {
                NavigationLink("Wi-Fi 传歌") { TransferView() }.accessibilityIdentifier("transfer")
                NavigationLink("批量导入与重复处理") { ImportDesk() }.accessibilityIdentifier("import-desk")
            }
            Section("存储与备份") {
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
                }.accessibilityIdentifier("licenses")
            }
        }
        .navigationTitle("设置")
    }
}
