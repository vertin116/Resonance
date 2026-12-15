import SwiftUI
import UniformTypeIdentifiers

private struct ExportPicker: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting:[file],asCopy:true)
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController,context:Context) {}
}

struct BackupView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(ImportModel.self) private var imports
    @State private var job: Task<Void,Never>?
    @State private var progress = 0.0
    @State private var action = ""
    @State private var message = ""
    @State private var export: URL?
    @State private var saving = false
    @State private var picking = false
    @State private var linking = false
    @State private var links = [URL]()
    @State private var preview: LibraryArchive?
    @State private var folder: URL?
    @State private var merge = true
    @State private var confirm = false
    private var db: LibraryRepository { player.library }

    var body: some View {
        Form {
            Section {
                Button("创建轻量备份") { build(false) }.accessibilityIdentifier("light-backup")
                Button("创建完整备份") { build(true) }.accessibilityIdentifier("full-backup")
                if export != nil { Button("存储到文件") { saving = true } }
            } header: { Text("本机导出") }
            footer: { Text("轻量备份不含音频和封面，需用内容相同的原文件重新关联。完整备份包含它们，不包含解码缓存。ZIP 未加密，请妥善保存。") }
                .disabled(job != nil)
            Section {
                Button("选择备份并校验") { picking = true }.accessibilityIdentifier("backup-choose")
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--motion-demo"), let export {
                    Button("校验演示备份") {
                        start("检查完整性") {
                            guard let folder else { return }
                            let dir = folder.appendingPathComponent("Check")
                            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                            preview = try await LibraryArchive.preview(export,into:dir)
                            progress = 1
                        }
                    }.accessibilityIdentifier("preview-sample")
                }
                #endif
                if let preview {
                    Text(preview.full ? "完整备份" : "轻量备份").font(.headline).accessibilityIdentifier("backup-type")
                    Text("共鸣 \(preview.app) · \(preview.created.formatted())")
                    Text("\(preview.songs.count) 首歌曲 · \(preview.playlists.count) 个歌单")
                    let ids = Set(db.tracks.map(\.id))
                    Text("相同 UUID · \(preview.songs.filter { ids.contains($0.id) }.count) 首")
                    if !preview.full {
                        Button("关联音频或文件夹 · \(links.count) 项") { linking = true }
                    }
                    Picker("恢复模式",selection:$merge) {
                        Text("合并，冲突保留本机").tag(true)
                        Text("完整替换").tag(false)
                    }
                    Text("恢复会停止播放并重建独立音乐库。请预留足够空间。合并时保留本机设置和同 ID 歌单，完整替换会恢复备份中的显示偏好。")
                    Button("恢复音乐库",role:.destructive) { confirm = true }
                }
            } header: { Text("恢复前预览") }
            footer: { Text("仅打开可信备份。SHA-256 可检查文件完整性，不能证明来源。") }
                .disabled(job != nil || imports.running || db.scanner.task != nil)
            if job != nil {
                ProgressView(action,value:progress)
                Button("取消操作") { job?.cancel() }
            }
            if !message.isEmpty { Text(message).accessibilityIdentifier("archive-status") }
        }
        .navigationTitle("备份与恢复")
        .sheet(isPresented:$saving) { if let export { ExportPicker(file:export) } }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.zip]) { result in
            do { inspect(try result.get()) } catch { message = error.localizedDescription }
        }
        .fileImporter(isPresented:$linking,allowedContentTypes:[.audio,.folder,.data],allowsMultipleSelection:true) { result in
            do { links = try result.get() } catch { message = error.localizedDescription }
        }
        .confirmationDialog(merge ? "合并并保留本机冲突项？" : "确认替换当前音乐库和显示偏好？",isPresented:$confirm) {
            Button("确认恢复",role:.destructive) { restore() }
        }
        .onDisappear {
            job?.cancel()
            if job == nil { cleanup() }
        }
    }

    private func cleanup() {
        if let folder { try? FileManager.default.removeItem(at:folder) }
        folder = nil; preview = nil; export = nil; links = []
    }

    private func start(_ label: String, operation: @escaping @MainActor () async throws -> Void) {
        guard job == nil else { return }
        message = ""
        progress = 0
        action = label
        job = Task {
            defer { job = nil }
            do { try await operation() }
            catch {
                message = Task.isCancelled ? "已取消，原音乐库未改变" : error.localizedDescription
                if Task.isCancelled { cleanup() }
            }
        }
    }

    private func build(_ full: Bool) {
        start("生成归档") {
            cleanup()
            let dir = try PackageFiles.scratch()
            folder = dir
            let file = dir.appendingPathComponent(full ? "Resonance-Full.zip" : "Resonance-Light.zip")
            let snapshot = try LibraryArchive(db,full:full)
            try await snapshot.export(from:db.files,to:file) { value in
                await MainActor.run { progress = value }
            }
            try Task.checkCancellation()
            export = file
            message = "已生成 \(snapshot.songs.count) 首歌曲的备份，请存储到文件。"
        }
    }

    private func inspect(_ zip: URL) {
        start("检查完整性") {
            cleanup()
            let dir = try PackageFiles.scratch()
            folder = dir
            preview = try await LibraryArchive.preview(zip,into:dir)
            progress = 1
        }
    }

    private func restore() {
        guard let preview, let folder else { return }
        start("正在重建音乐库") {
            let id = UUID()
            let target = LibraryRepository.generation(id)
            do {
                let restored = try await db.rebuild(preview,unpacked:folder,merge:merge,links:links,destination:target) {
                    progress = $0
                }
                let values = try preview.preferencesData()
                try Task.checkCancellation()
                try Data(id.uuidString.utf8).write(to:LibraryRepository.pointer,options:.atomic)
                let settings = UserDefaults.standard
                if !merge {
                    for key in LibraryArchive.preferences { settings.set(values[key],forKey:key) }
                } else if let data = values["smartLists"] as? Data,
                          let incoming = try? JSONDecoder().decode([SmartList].self,from:data) {
                    let current = (try? JSONDecoder().decode([SmartList].self,from:settings.data(forKey:"smartLists") ?? Data())) ?? []
                    let ids = Set(current.map(\.id))
                    settings.set(try? JSONEncoder().encode(current + incoming.filter { !ids.contains($0.id) }),forKey:"smartLists")
                }
                cleanup()
                player.activate(restored)
            } catch {
                try? FileManager.default.removeItem(at:target)
                throw error
            }
        }
    }
}
