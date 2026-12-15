import SwiftUI

@MainActor @Observable final class ImportModel {
    var picking = false
    private(set) var fraction = 0.0
    private(set) var label = ""
    private(set) var task: Task<Void,Never>?
    private(set) var running = false
    var report: String?
    var summary = ImportSummary()
    var policy = DuplicatePolicy.skip
    var replaceConfirmed = false
    var retry = [URL]()

    func start(_ urls: [URL], into library: LibraryRepository) {
        guard !running, task == nil, !urls.isEmpty else { return }
        let choice: DuplicatePolicy = policy == .replace && !replaceConfirmed ? .skip : policy
        replaceConfirmed = false
        task = Task {
            defer { task = nil; policy = .skip }
            let result = await run(urls,into:library,policy:choice)
            if !result.errors.isEmpty || result.duplicates > 0 || Task.isCancelled || urls.contains(where: { $0.pathExtension.lowercased() == "zip" || $0.hasDirectoryPath }) {
                report = result.text
            }
        }
    }

    func run(_ urls: [URL], into library: LibraryRepository, policy: DuplicatePolicy = .skip) async -> ImportSummary {
        if running { return ImportSummary(errors:[TransferError.busy.localizedDescription]) }
        running = true
        fraction = 0
        summary = ImportSummary()
        retry = []
        let scope = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            scope.forEach { $0.stopAccessingSecurityScopedResource() }
            running = false
        }
        do {
            let scratch = try PackageFiles.scratch()
            defer { try? FileManager.default.removeItem(at:scratch) }
            var files = [URL]()
            for url in urls {
                label = "检查 · " + url.lastPathComponent
                do {
                    try Task.checkCancellation()
                    let batch = try await PackageFiles.list(url,scratch:scratch)
                    guard files.count + batch.count <= 8192 else { throw TransferError.size }
                    files += batch
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    summary.errors.append(url.lastPathComponent + " · " + error.localizedDescription)
                    retry.append(url)
                }
            }
            guard !files.isEmpty else { throw TransferError.format }
            let art = files.filter { PackageFiles.art.contains($0.pathExtension.lowercased()) }
            let sidecars = files.filter(LyricsRepository.isSidecar)
            let audio = files.filter { !LyricsRepository.isSidecar($0) && !PackageFiles.art.contains($0.pathExtension.lowercased()) }
            var imported = [(URL,Track)]()
            for (index,url) in (audio + sidecars + art).enumerated() {
                try Task.checkCancellation()
                label = "\(index+1) / \(files.count) · \(url.lastPathComponent)"
                do {
                    let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                    let folder = url.deletingLastPathComponent()
                    if LyricsRepository.isSidecar(url) || PackageFiles.art.contains(url.pathExtension.lowercased()) {
                        let shared = ["cover","folder","front","album"].contains(stem) && !LyricsRepository.isSidecar(url)
                        let matches = audio.isEmpty ? library.tracks.filter {
                            (library.profiles[$0.id]?.stem ?? $0.title).lowercased() == stem
                        } : imported.filter {
                            $0.0.deletingLastPathComponent() == folder &&
                            (shared || $0.0.deletingPathExtension().lastPathComponent.lowercased() == stem)
                        }.map(\.1)
                        guard !matches.isEmpty, matches.count == 1 || shared else { throw LyricFailure.ambiguous }
                        if LyricsRepository.isSidecar(url) {
                            let version = try await LyricsRepository.file(url)
                            try library.lyrics.add(version,to:matches[0],select:false)
                            summary.lyrics += 1
                        } else {
                            let data = try await PackageFiles.cover(url)
                            for song in matches where library.artKey(song).url == nil {
                                try library.edit(song,fields:library.values(song),jpeg:data)
                                summary.covers += 1
                            }
                        }
                    } else {
                        let total = files.count
                        let track = try await library.add(url,policy:policy) { [weak self] value in
                            await self?.update((Double(index)+value*0.95)/Double(total))
                        }
                        imported.append((url,track))
                        summary.songs += 1
                    }
                } catch is CancellationError { throw CancellationError() }
                catch MusicError.duplicate { summary.duplicates += 1 }
                catch {
                    summary.errors.append(url.lastPathComponent + " · " + error.localizedDescription)
                    if urls.contains(url) { retry.append(url) }
                }
                fraction = Double(index+1)/Double(files.count)
            }
            if !Task.isCancelled && !imported.isEmpty { library.batch.enqueue(imported.map(\.1),in:library,playback:false) }
        } catch is CancellationError { summary.errors.append("已取消，保留已导入的歌曲") }
        catch { summary.errors.append(error.localizedDescription) }
        return summary
    }

    private func update(_ value: Double) { fraction = value }
}

struct ImportDesk: View {
    @Environment(ImportModel.self) private var model
    @Environment(PlaybackCoordinator.self) private var player
    @State private var confirm = false
    var body: some View {
        @Bindable var imports = model
        Form {
            Section {
                Picker("完全相同的文件",selection:$imports.policy) {
                    ForEach(DuplicatePolicy.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
                }
                Button("选择文件、文件夹或 ZIP") {
                    if model.policy == .replace { confirm = true } else { model.picking = true }
                }
            } footer: {
                Text("仅按 SHA-256 判断重复。同名不同内容分别保留。ZIP 内同目录同名歌词和图片自动关联，cover 或 folder 为专辑补缺。更新相同副本保留原有编辑。")
            }.disabled(model.running)
            Section("最近一次导入") {
                if model.running {
                    Text(model.label)
                    ProgressView(value:model.fraction)
                    Button("取消导入") { model.task?.cancel() }
                }
                Text(model.summary.text).accessibilityIdentifier("import-results")
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--motion-demo") {
                    Button("导入演示 ZIP") {
                        do {
                            let dir = try PackageFiles.scratch()
                            try DemoLibrary.artwork(0).write(to:dir.appendingPathComponent("cover.jpg"))
                            let zip = try PackageFiles.fixture(dir)
                            Task {
                                _ = await model.run([zip],into:player.library)
                                try? FileManager.default.removeItem(at:dir)
                            }
                        } catch { model.report = error.localizedDescription }
                    }.accessibilityIdentifier("sample-zip")
                }
                #endif
                if !model.retry.isEmpty && !model.running {
                    Button("重试失败文件") { model.policy = .skip; model.start(model.retry,into:player.library) }
                }
                NavigationLink("查看已有歌曲与重复项") { SpaceView() }
            }
        }.navigationTitle("批量导入")
        .confirmationDialog("确认用所选文件更新内容完全相同的副本？",isPresented:$confirm) {
            Button("确认并选择",role:.destructive) { model.replaceConfirmed = true; model.picking = true }
        }
        .onDisappear { if !model.running { model.policy = .skip } }
    }
}
