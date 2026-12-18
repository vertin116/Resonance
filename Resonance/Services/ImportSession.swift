import UIKit
@preconcurrency import BackgroundTasks

enum ImportPhase: String, Codable {
    case waiting = "等待处理", working = "正在导入", paused = "已暂停", suspended = "等待恢复"
    case done = "已完成", partial = "部分失败", cancelled = "已取消", failed = "导入失败"
    var resumable: Bool { [.waiting,.working,.paused,.suspended].contains(self) }
}

struct ImportJournal: Codable, Sendable {
    struct Source: Codable, Sendable {
        let url: URL
        let bookmark: Data?
        func resolve() -> URL {
            var stale = false
            if let bookmark, let item = try? URL(resolvingBookmarkData:bookmark,options:.withoutUI,
                                                relativeTo:nil,bookmarkDataIsStale:&stale) { return item }
            return url
        }
    }
    var sources = [Source]()
    var policy = DuplicatePolicy.skip
    var phase = ImportPhase.waiting
    var total = 0
    var completed = [String:UUID]()
    var planned = [String:UUID]()
    var duplicates = Set<String>()
    var failures = [String:String]()
    var summary = ImportSummary()
    var inbox: UUID?
    var processed: Int { completed.count + failures.count + duplicates.count }
    static func location(_ files: MusicFiles) -> URL {
        files.root.deletingLastPathComponent().appendingPathComponent("ImportTask.json")
    }
    func save(_ files: MusicFiles) throws {
        try JSONEncoder().encode(self).write(to:Self.location(files),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    static func load(_ files: MusicFiles) -> Self? {
        guard let bytes = try? Data(contentsOf:location(files)) else { return nil }
        return try? JSONDecoder().decode(Self.self,from:bytes)
    }
    static func capture(_ urls:[URL]) async -> [Source] {
        urls.map { Source(url:$0,bookmark:try? $0.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil)) }
    }
    static func resolve(_ sources:[Source]) async -> [URL] { sources.map { $0.resolve() } }
}

@MainActor final class ImportBackground {
    static let shared = ImportBackground()
    private let identifier = "dev.example.Resonance.import"
    private var registered = false
    private var short = UIBackgroundTaskIdentifier.invalid
    private var expire: (() -> Void)?
    private var finish: ((Bool) -> Void)?
    private var progress: Progress?
    private var generation = UUID()

    func begin(_ stop: @escaping () -> Void) {
        let ticket = UUID()
        generation = ticket
        expire = stop
        short = UIApplication.shared.beginBackgroundTask(withName:"音乐导入") { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                if self.finish == nil { self.expire?() }
                self.endShort()
            }
        }
        guard #available(iOS 26.0,*), UIApplication.shared.applicationState == .active else { return }
        if !registered {
            registered = BGTaskScheduler.shared.register(forTaskWithIdentifier:identifier,using:.main) { task in
                MainActor.assumeIsolated {
                    guard let process = task as? BGContinuedProcessingTask else {
                        task.setTaskCompleted(success:false); return
                    }
                    ImportBackground.shared.attach(process)
                }
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier:identifier,title:"导入本地音乐",subtitle:"正在检查文件")
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) }
        catch { /* The short assertion and durable checkpoint remain available. */ }
    }

    @available(iOS 26.0,*)
    private func attach(_ task: BGContinuedProcessingTask) {
        guard expire != nil, finish == nil else { task.setTaskCompleted(success:false); return }
        let ticket = generation
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.expire?()
                self.end(false)
            }
        }
        finish = { task.setTaskCompleted(success:$0) }
        progress = task.progress
        endShort()
    }
    func update(_ n:Int,total:Int) {
        guard total > 0 else { return }
        progress?.totalUnitCount = Int64(total)
        progress?.completedUnitCount = Int64(min(n,total))
    }
    private func endShort() {
        if short != .invalid { UIApplication.shared.endBackgroundTask(short); short = .invalid }
    }
    func end(_ success:Bool) {
        generation = UUID()
        expire = nil
        finish?(success)
        finish = nil
        progress = nil
        endShort()
    }
}

enum ImportWorkers {
    static func heavy(_ urls:[URL]) async -> Bool {
        urls.contains { ["ogg","opus","oga"].contains($0.pathExtension.lowercased()) ||
            ((try? $0.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0) > 64*1024*1024 }
    }
    struct Prepared: Sendable {
        let offset: Int
        let result: Result<ImportedFile,Error>
    }
    static func run(_ input:[(URL,UUID)],files:MusicFiles,limit:Int) async -> [Prepared] {
        await withTaskGroup(of:Prepared.self) { group in
            var next = 0
            var output = [Prepared]()
            while next < input.count || !group.isEmpty {
                while next < input.count && next-output.count < limit {
                    let index = next
                    next += 1
                    group.addTask {
                        do {
                            let file = try await files.prepare(input[index].0,id:input[index].1) { _ in }
                            return Prepared(offset:index,result:.success(file))
                        } catch { return Prepared(offset:index,result:.failure(error)) }
                    }
                }
                if let item = await group.next() { output.append(item) }
            }
            return output.sorted { $0.offset < $1.offset }
        }
    }
}
