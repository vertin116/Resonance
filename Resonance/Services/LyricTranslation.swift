import Foundation
import Translation
import Observation

extension LyricLanguages {
    static func available() async -> [String] {
        #if targetEnvironment(simulator)
        return []
        #else
        let languages = await LanguageAvailability().supportedLanguages
        return Array(Set(languages.map(code))).sorted { label($0) < label($1) }
        #endif
    }

    static func check(_ source: String, _ target: String, download: Bool) async throws {
        #if targetEnvironment(simulator)
        throw TranslationIssue.simulator
        #else
        let status = await LanguageAvailability().status(from: Locale.Language(identifier:source),
                                                         to: Locale.Language(identifier:target))
        switch status {
        case .installed: return
        case .supported:
            if !download { throw TranslationIssue.resources }
        case .unsupported: throw TranslationIssue.unsupported
        @unknown default: throw TranslationIssue.unsupported
        }
        #endif
    }
}

@MainActor @Observable final class LyricTranslation {
    var page: BilingualPage?
    var displayRevision = UUID()
    var display: LyricsDocument?
    var choice = TranslationChoice.preferred
    var language = ""
    var message: String?
    var issue: TranslationIssue?
    var replacing = false
    var busy = false
    var completed = 0
    var total = 0
    var batch: TranslationBatch?
    var hasText = false
    var hasRoman = false
    var attribution = ""
    private var generation = UUID()
    private var work: Task<Void,Never>?
    private var queue = [TranslationBatch]()
    private var output = [Int:String]()
    private var source = ""
    private var origin = TranslationRecord.Origin.apple
    private var repository: TranslationStore?
    private var preferHuman = true

    func load(_ version: LyricVersion?, song: UUID, target: String, store: TranslationStore,
              human: Bool, automatic: Bool, timing: Calibration? = nil) async {
        cancel()
        let token = generation
        page = nil
        display = nil
        choice = .preferred
        language = ""
        preferHuman = human
        repository = store
        guard let version else { return }
        do {
            var value = try await Task.detached {
                let key = TranslationKey(song:song,version:version,target:target)
                let doc = try version.document()
                return try BilingualPage(key:key,original:timing?.apply(doc) ?? doc,origin:version.source)
            }.value
            guard token == generation, !Task.isCancelled else { return }
            // Resolve both caches before mounting the reader. Publishing every intermediate
            // page restarted the display projection during the first scroll/layout pass.
            var readError: String?
            do {
                value.edits = try await store.read(value.key,manual:true)?.lines ?? [:]
                guard token == generation, !Task.isCancelled else { return }
                value.machine = try await store.read(value.key,manual:false)
            } catch {
                // Keep the original and any successfully decoded manual lines visible.
                readError = error.localizedDescription
            }
            guard token == generation, !Task.isCancelled else { return }
            page = value
            refresh()
            if let readError { message = readError; return }
            if automatic && !hasText { start() }
        } catch {
            if token == generation && !Task.isCancelled { message = error.localizedDescription }
        }
    }

    func refresh() {
        guard let page else { return }
        let doc = page.display(choice,preferHuman:preferHuman)
        display = doc
        displayRevision = UUID()
        hasText = doc.lines.contains { !$0.translation.isEmpty }
        hasRoman = doc.lines.contains { !$0.pronunciation.isEmpty }
        var labels = [String]()
        if !page.edits.isEmpty && (choice == .manual || choice == .preferred) { labels.append("手动") }
        if choice == .original || choice == .preferred {
            if page.original.lines.contains(where: { !$0.translation.isEmpty }) { labels.append(page.origin.rawValue) }
        }
        if let machine = page.machine, choice == .machine || choice == .preferred {
            labels.append(machine.origin == .apple ? "Apple 机器翻译" : "模拟译文")
        }
        attribution = labels.joined(separator:" · ")
    }

    func cancel() {
        generation = UUID()
        work?.cancel()
        work = nil
        batch = nil
        queue = []
        output = [:]
        busy = false
        completed = 0
        total = 0
        issue = nil
        message = nil
    }

    func fail(_ error: Error) {
        busy = false
        batch = nil
        issue = error as? TranslationIssue
        message = error.localizedDescription
    }

    func start(replace: Bool = false, download: Bool = false) {
        guard let page, !busy else { return }
        cancel()
        busy = true
        replacing = replace
        let token = generation, input = language
        origin = .apple
        work = Task {
            do {
                let planning = Task.detached { try LyricLanguages.groups(page,override:input,replace:replace) }
                let groups = try await withTaskCancellationHandler {
                    try await planning.value
                } onCancel: { planning.cancel() }
                try Task.checkCancellation()
                guard token == generation else { return }
                total = groups.reduce(0) { $0 + $1.rows.count }
                source = groups.map(\.language).joined(separator:",")
                output = replace ? [:] : (page.machine?.lines ?? [:])
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--test-library") {
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("--missing-model") { throw TranslationIssue.resources }
                    if args.contains("--translation-failure") { throw TranslationIssue.incomplete }
                    if args.contains("--simulate-translation") {
                        origin = .demonstration
                        try await Task.sleep(for:.seconds(3))
                        try Task.checkCancellation()
                        guard token == generation else { return }
                        let samples = ["月光轻轻落在我们停靠的小船上","我在旧码头留下一封信，等海风穿过安静的小镇，送到你身旁","星光会照亮归家的路"]
                        for i in groups.flatMap(\.rows) where samples.indices.contains(i) { output[i] = samples[i] }
                        try await save(token)
                        return
                    }
                }
                #endif
                for group in groups {
                    try await LyricLanguages.check(group.language,page.key.target,download:download)
                    try Task.checkCancellation()
                    guard token == generation else { return }
                    for start in stride(from:0,to:group.rows.count,by:24) {
                        queue.append(TranslationBatch(key:page.key,source:group.language,
                                                      rows:Array(group.rows.dropFirst(start).prefix(24)),
                                                      document:page.original,prepare:download && start == 0))
                    }
                }
                batch = queue.removeFirst()
            } catch {
                if token == generation && !Task.isCancelled { fail(error) }
            }
        }
    }

    func accepts(_ item: TranslationBatch) -> Bool {
        batch?.id == item.id && page?.key == item.key && busy
    }

    func receive(_ item: TranslationBatch, values: [Int:String]) {
        guard accepts(item) else { return }
        output.merge(values) { _,new in new }
        completed += values.count
        if !queue.isEmpty { batch = queue.removeFirst(); return }
        batch = nil
        let token = generation
        work = Task {
            do { try await save(token) }
            catch { if token == generation && !Task.isCancelled { fail(error) } }
        }
    }

    private func save(_ token: UUID) async throws {
        guard let page, let repository, generation == token else { return }
        let value = TranslationRecord(key:page.key,source:source,origin:origin,lines:output)
        try await repository.save(value)
        guard generation == token && !Task.isCancelled else { return }
        self.page?.machine = value
        choice = .preferred
        busy = false
        refresh()
    }

    func edit(_ edits: [Int:String]) async throws {
        guard let page, let repository else { return }
        cancel()
        let token = generation
        let record = TranslationRecord(key:page.key,source:language.isEmpty ? "auto" : language,
                                       origin:.manual,lines:edits.filter { !$0.value.isEmpty })
        try await repository.save(record)
        guard generation == token else { return }
        self.page?.edits = record.lines
        choice = .preferred
        refresh()
    }
}
