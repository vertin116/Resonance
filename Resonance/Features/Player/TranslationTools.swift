import SwiftUI
import Translation
import UniformTypeIdentifiers

// The session stays inside the framework callback. Only value types cross to the UI.
struct TranslationRunner: View {
    let model: LyricTranslation
    let item: TranslationBatch

    var body: some View {
        Color.clear.frame(width:1,height:1)
            .translationTask(source:Locale.Language(identifier:item.source),
                             target:Locale.Language(identifier:item.key.target),
                             action:Self.action(model,item))
    }

    nonisolated private static func action(_ model: LyricTranslation, _ batch: TranslationBatch)
        -> (TranslationSession) async -> Void {
        { session in
            do {
                try Task.checkCancellation()
                guard await model.accepts(batch) else { return }
                if batch.prepare { try await session.prepareTranslation() }
                try Task.checkCancellation()
                let requests = batch.rows.map {
                    TranslationSession.Request(sourceText:batch.document.lines[$0].text,clientIdentifier:String($0))
                }
                let responses = try await session.translations(from:requests)
                let values = try batch.aligned(responses.map { ($0.clientIdentifier,$0.targetText) })
                await model.receive(batch,values:values)
            } catch {
                if Task.isCancelled {
                    if #available(iOS 26.0, *) { session.cancel() }
                    return
                }
                await MainActor.run { if model.accepts(batch) { model.fail(error) } }
            }
        }
    }
}

struct LanguageMenu: View {
    let title: String
    @Binding var selection: String
    var auto = false
    @State private var codes = [String]()

    var body: some View {
        Picker(title,selection:$selection) {
            if auto { Text("自动识别").tag("") }
            if !selection.isEmpty && !codes.contains(selection) {
                Text(LyricLanguages.label(selection)).tag(selection)
            }
            ForEach(codes,id:\.self) { code in Text(LyricLanguages.label(code)).tag(code) }
        }
        .task { codes = await LyricLanguages.available() }
    }
}

struct TranslationPanel: View {
    @Bindable var model: LyricTranslation
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lyTranslation") private var visible = true
    @AppStorage("lyMachine") private var allowed = true
    @AppStorage("lyTarget") private var target = "zh-Hans"
    @State private var editing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("显示来源") {
                    Picker("译文", selection:$model.choice) {
                        ForEach(TranslationChoice.allCases,id:\.rawValue) { value in
                            Text(value.rawValue).tag(value)
                        }
                    }
                    .onChange(of:model.choice) { _,_ in model.refresh(); visible = true }
                    if !model.attribution.isEmpty { Text(model.attribution).foregroundStyle(.secondary) }
                    Button("手动编辑或导入译文") { editing = true }
                        .disabled(model.busy || model.page == nil)
                        .accessibilityIdentifier("edit-translation")
                }
                Section {
                    LanguageMenu(title:"原文语言",selection:$model.language,auto:true)
                    LanguageMenu(title:"目标语言",selection:$target)
                } footer: {
                    Text("按整行翻译，保留时间轴。混合语言可手动指定原文语言。语言列表以此设备提供的选项为准。")
                }.disabled(model.busy)
                Section {
                    if model.busy {
                        TranslationProgress(model:model)
                    } else {
                        if let message = model.message {
                            Text(message).foregroundStyle(.secondary).accessibilityIdentifier("translation-reason")
                        }
                        if allowed {
                            if model.issue == .resources {
                                Button("下载并翻译") { begin(replace:model.replacing,download:true) }.accessibilityIdentifier("download-translation")
                            }
                            Button(model.message == nil ? "翻译缺失行" : "重新尝试") { begin(replace:model.message != nil && model.replacing) }
                                .accessibilityIdentifier("start-translation")
                            if model.page?.machine != nil || model.hasText {
                                Button("重新翻译 · 保留手动编辑") { begin(replace:true) }
                            }
                        } else { Text("请在「歌词与联网」中允许机器翻译。") }
                    }
                } header: { Text("Apple 设备端翻译") }
                footer: {
                    Text("首次使用可能需要下载系统语言资源。机器译文单独保存，可切换来源。重新翻译不会改写歌词自带的译文。")
                }
            }
            .navigationTitle("歌词翻译").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() }.accessibilityIdentifier("close-translation") }
            .sheet(isPresented:$editing) {
                if let page = model.page { TranslationEditor(model:model,page:page) }
            }
        }
    }

    private func begin(replace: Bool = false, download: Bool = false) {
        visible = true
        dismiss()
        model.start(replace:replace,download:download)
    }
}

struct TranslationProgress: View {
    let model: LyricTranslation
    var body: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(model.total == 0 ? "识别语言…" : "翻译中 \(model.completed)/\(model.total)")
                .font(.caption).monospacedDigit().accessibilityIdentifier("translation-progress")
            Spacer()
            Button("取消") { model.cancel() }.accessibilityIdentifier("cancel-translation")
        }
    }
}

private struct TranslationEditor: View {
    let model: LyricTranslation
    let page: BilingualPage
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lyTranslation") private var visible = true
    @State private var values: [Int:String] = [:]
    @State private var picking = false
    @State private var errorText: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("导入逐行译文") { picking = true }
                    if let errorText { Text(errorText).foregroundStyle(.red) }
                } footer: { Text("TXT 按相同行数配对，LRC 或 TTML 还需时间一致。空白输入使用原有译文。导入后请核对再保存。") }
                ForEach(page.original.lines.indices,id:\.self) { i in
                    VStack(alignment:.leading,spacing:8) {
                        Text(page.original.lines[i].text).font(.headline)
                        let hint = model.display?.lines[i].translation ?? ""
                        TextField(hint.isEmpty ? "输入译文" : hint,
                                  text:Binding(get:{ values[i] ?? "" },set:{ values[i] = $0 }),axis:.vertical)
                            .accessibilityIdentifier("translation-line-\(i)")
                    }
                }
            }
            .navigationTitle("编辑译文").navigationBarTitleDisplayMode(.inline)
            .onAppear { values = page.edits }
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                guard model.page?.key == page.key else { throw TranslationIssue.mismatch }
                                try await model.edit(values)
                                visible = true
                                dismiss()
                            } catch { errorText = error.localizedDescription }
                        }
                    }.disabled(saving)
                }
            }
            .fileImporter(isPresented:$picking,allowedContentTypes:[.data]) { result in
                Task {
                    do {
                        let version = try await LyricsRepository.file(result.get())
                        values = try await Task.detached { try page.importLines(version.document()) }.value
                        errorText = nil
                    } catch { errorText = error.localizedDescription }
                }
            }
        }
    }
}

struct TranslationPreferences: View {
    @Environment(PlaybackCoordinator.self) private var player
    @AppStorage("lyTranslation") private var visible = true
    @AppStorage("lyMachine") private var allowed = true
    @AppStorage("lyAutomatic") private var automatic = false
    @AppStorage("lyHuman") private var human = true
    @AppStorage("lyTarget") private var target = "zh-Hans"
    @AppStorage("lyRatio") private var ratio = 0.60
    @AppStorage("lyAlpha") private var alpha = 0.88
    @State private var clear = false
    @State private var status = ""
    @State private var panel = false
    @State private var model = LyricTranslation()
    @State private var resourceSource = "en"
    @State private var resourceStatus = ""
    @State private var preparation: TranslationSession.Configuration?

    var body: some View {
        Form {
            Section("双语排版") {
                Toggle("默认显示译文",isOn:$visible)
                Slider(value:$ratio,in:0.5...0.65,step:0.05) { Text("译文字号") }
                Text("译文字号 · 原文的 \(Int((ratio*100).rounded()))%").font(.caption)
                LabeledContent("译文不透明度") { Slider(value:$alpha,in:0.6...1) }
                Text("The tide is turning").font(.title.bold())
                Text("潮水正在转向").font(.system(size:28*ratio)).opacity(alpha)
            }
            Section {
                Toggle("优先使用人工译文",isOn:$human)
                Toggle("允许使用机器翻译",isOn:$allowed)
                Toggle("缺少译文时自动翻译",isOn:$automatic).disabled(!allowed)
                LanguageMenu(title:"默认目标语言",selection:$target)
            } footer: {
                Text("自动翻译仅在打开无译文的歌词页且系统语言已安装时执行。手动编辑始终优先。音译仅显示文件提供的读音。")
            }
            Section("语言资源") {
                LanguageMenu(title:"原文语言",selection:$resourceSource)
                Button("检查并准备语言资源") {
                    Task {
                        do {
                            try await LyricLanguages.check(resourceSource,target,download:false)
                            resourceStatus = "语言资源已安装，可离线使用。"
                        } catch TranslationIssue.resources {
                            resourceStatus = "请在系统提示中确认下载。"
                            preparation = TranslationSession.Configuration(source:Locale.Language(identifier:resourceSource),
                                                                          target:Locale.Language(identifier:target))
                        } catch { resourceStatus = error.localizedDescription }
                    }
                }.disabled(!allowed || preparation != nil)
                if !resourceStatus.isEmpty { Text(resourceStatus) }
                Text("已下载的语言由系统共享。可在系统「翻译」App 中管理和移除。").font(.footnote)
            }
            Section {
                Button("当前歌曲 · 编辑或重新翻译") { panel = true }.disabled(model.page == nil)
                Button("清理机器翻译缓存",role:.destructive) { clear = true }
                if !status.isEmpty { Text(status) }
            }
        }
        .navigationTitle("双语歌词")
        .task(id:loadKey) {
            if let song = player.current {
                await model.load(try? player.library.lyrics.book(song).active,song:song.id,target:target,
                                 store:player.library.lyrics.translations,human:human,automatic:false)
            } else { model.cancel(); model.page = nil }
        }
        .sheet(isPresented:$panel) { TranslationPanel(model:model) }
        .background { if let batch = model.batch { TranslationRunner(model:model,item:batch).id(batch.id) } }
        .translationTask(preparation,action:Self.prepare { text in
            resourceStatus = text
            preparation = nil
        })
        .onDisappear { model.cancel() }
        .onChange(of:allowed) { _,on in if !on { automatic = false; model.cancel() } }
        .confirmationDialog("清理所有机器译文？保留手动译文和原歌词。",isPresented:$clear) {
            Button("清理",role:.destructive) {
                model.cancel()
                Task {
                    do {
                        try await player.library.lyrics.translations.clearMachine(player.library.tracks.map(\.id))
                        model.page?.machine = nil
                        model.refresh()
                        status = "已清理机器译文"
                    } catch { status = error.localizedDescription }
                }
            }
        }
        .safeAreaInset(edge:.bottom) {
            if model.busy { TranslationProgress(model:model).padding().background(.regularMaterial) }
            else if let message = model.message { Text(message).font(.footnote).padding() }
        }
    }

    nonisolated private static func prepare(_ update: @escaping @MainActor @Sendable (String) -> Void)
        -> (TranslationSession) async -> Void {
        { session in
            do {
                try await session.prepareTranslation()
                await update("语言资源已准备好。")
            } catch { await update(error.localizedDescription) }
        }
    }

    private var loadKey: String { (player.current?.id.uuidString ?? "") + target + String(human) }
}
