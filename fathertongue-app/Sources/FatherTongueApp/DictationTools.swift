import UniformTypeIdentifiers
import SwiftUI
import AppKit
import FatherTongueCore

struct DictationTools: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var controller: DictationController
    let manage: (CatalogSection) -> Void

    var body: some View {
        switch controller.page {
        case .basic: EmptyView()
        case .writing:
            profileEditor($controller.options.standard, isDefault: true)
        case .translation: translationSettings
        case .applications: applications
        }
    }

    private func hint(_ key: String) -> some View {
        Text(ui.t(key)).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: 360, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func box<Content: View>(_ title: String, category: CatalogSection? = nil,
                                    @ViewBuilder content: @escaping () -> Content) -> some View {
        SettingsGroup(title: ui.t(title), manageTitle: ui.t("モデルを管理…"),
                      manage: category.map { target in { manage(target) } }, content: content)
    }

    @ViewBuilder private func editorPicker(_ profile: Binding<WritingProfile>) -> some View {
        let value = profile.wrappedValue
        let service = ui.services
        let remote = value.usesPlan
        let accountMatches = value.planAccount != nil && value.planAccount == service.account?.activeClientId
        let available = accountMatches && service.available.contains { $0.id == value.planModel }
        let current = remote ? (available ? "cloud." + (value.planModel ?? "") : "unavailable") : value.editor.rawValue
        let binding = Binding<String>(get: { current }, set: { id in
            var next = profile.wrappedValue
            if let local = WritingModel(rawValue: id) {
                next.planModel = nil
                next.planAccount = nil
                next.editor = local
            } else if let model = service.available.first(where: { "cloud." + $0.id == id }) {
                next.planModel = model.id
                next.planAccount = service.account?.activeClientId
            } else { return }
            profile.wrappedValue = next
        })
        Picker(ui.t("整形モデル"), selection: binding) {
            ForEach(WritingModel.allCases.filter { $0.installed || $0 == value.editor }) {
                Text($0.title).tag($0.rawValue)
            }
            if value.style != .verbatim {
                if remote && !available {
                    let state = service.ready ? (accountMatches ? "モデルを利用できません" : "別のアカウントのモデルです") : service.connectionKey
                    Text("ChatGPT · " + ui.t(state)).tag(current).disabled(true)
                }
                if !service.available.isEmpty {
                    Section(ui.t("ChatGPT · 確定した文章をOpenAIに送信")) {
                        ForEach(service.available) { model in
                            Text(model.title).tag("cloud." + model.id)
                        }
                    }
                }
            }
        }.disabled(!value.usesEditor(for: controller.source))
        if remote {
            hint("入力終了後、確定した文章と整形の指示をOpenAIに送信します。音声と画面の内容はMac内で扱います。")
            if !available {
                Button(ui.t("外部サービス…")) { ui.openSettings?(.services) }
            } else { Link(ui.t("ChatGPTの利用枠を確認"), destination: ExternalServices.usage) }
        }
    }

    private func profileEditor(_ profile: Binding<WritingProfile>, isDefault: Bool) -> some View {
        let value = profile.wrappedValue
        return box(isDefault ? "文章の仕上げ" : "このアプリでの入力方法", category: .writing) {
            Picker(ui.t("文章整形"), selection: profile.style) {
                ForEach(WritingStyle.allCases, id: \.self) { Text(ui.t($0.rawValue)).tag($0) }
            }
            if value.style == .custom {
                TextField(ui.t("整形の指示"), text: profile.prompt, axis: .vertical)
                    .lineLimit(2...4).textFieldStyle(.roundedBorder)
                    .onChange(of: value.prompt) { _, text in
                        if text.count > 500 { profile.prompt.wrappedValue = String(text.prefix(500)) }
                    }
                if value.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    hint("整形の指示を入力してください")
                }
            }
            editorPicker(profile)
            if !value.usesEditor(for: controller.source) {
                hint("「そのまま」では文章整形も画面の参照も行いません。")
            } else if !value.usesPlan, value.editor == .apple, let source = controller.source, !DictationProcessing.supportsEditing(source) {
                Text(ui.t("この言語でApple Intelligenceを利用できません")).foregroundStyle(.orange)
            } else if !value.usesPlan && !value.editor.installed {
                Text(ui.t("文章整形モデルが見つかりません")).foregroundStyle(.orange)
            }
            Toggle(ui.t("音声入力辞書を使う"), isOn: profile.useDictionary)
            if controller.supportsJapanese {
                let scope = controller.automatic ? " · " + ui.languageName(.ja) : ""
                Toggle(ui.t("固有名詞を文脈から補正") + scope, isOn: profile.correctNames)
            }
            if !value.usesPlan {
                Toggle(ui.t("画面全体の文字を参考にする"), isOn: profile.useScreen)
                    .disabled(value.style == .verbatim)
                if value.useScreen && value.style != .verbatim {
                    ScreenAccess(ui: ui, controller: controller)
                }
            }
            if !isDefault { translationDefaults(profile) }
            if isDefault {
                HStack {
                    Button(ui.t("辞書"), systemImage: "book.closed") { ui.navigate?(.dictionary) }
                    Button(ui.t("スニペット"), systemImage: "text.quote") { ui.navigate?(.snippets) }
                }
            }
        }
    }

    @ViewBuilder private func translationDefaults(_ profile: Binding<WritingProfile>) -> some View {
        Toggle(ui.t("録音開始時に翻訳をオンにする"), isOn: profile.translate)
        let input = controller.source
        let preferred = ui.nativeLanguage == input ? ui.nativeLanguage.alternative(preferred: ui.frequent) : ui.nativeLanguage
        Picker(ui.t("翻訳先"), selection: Binding(get: {
            let fixed = SpeechLanguage(rawValue: profile.wrappedValue.destination)
            return fixed == input ? nil : fixed
        }, set: { profile.destination.wrappedValue = $0?.rawValue ?? "native" })) {
            Text(ui.t(input == ui.nativeLanguage ? "デフォルト（{language}）" : "母国語（{language}）",
                      ["language": ui.languageName(preferred)])).tag(nil as SpeechLanguage?)
            Divider()
            ForEach(ui.languages.filter { $0 != input }) {
                Text(ui.languageName($0)).tag($0 as SpeechLanguage?)
            }
        }
    }

    private var translationSettings: some View {
        box("翻訳して入力", category: .translation) {
            translationDefaults($controller.options.standard)
            hint(controller.automatic ? "話した言語と翻訳先が同じ場合は、翻訳せずに入力します。" :
                 "録音中に「翻訳して入力」と翻訳先を選べます。翻訳先は次回も使います。")
            Picker(ui.t("翻訳モデル"), selection: $controller.options.engineID) {
                ForEach(TranslationEngine.allCases.filter {
                    $0 != .laya && ($0.runtimeInstalled || $0 == controller.options.engine)
                }) { Text(ui.t($0.title)).tag($0.rawValue) }
            }
            if controller.options.standard.translate && !controller.automatic {
                let engine = controller.options.engine
                if ui.translationStatus[engine] == .unsupported {
                    hint("この言語には未対応")
                } else if ui.translationStatus[engine] == .missing {
                    hint("翻訳用の言語データをダウンロードしてください。")
                }
            }
        }
    }

    private func addApp(id: String, name: String) {
        if !controller.options.rules.contains(where: { $0.id == id }) {
            var profile = controller.options.standard
            profile.useScreen = false
            controller.options.rules.append(AppWritingRule(id: id, name: name, profile: profile))
        }
        controller.selectedRule = id
    }

    private var applications: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(ui.t("アプリ"), selection: $controller.selectedRule) {
                    if controller.options.rules.isEmpty { Text(ui.t("未設定")).tag("") }
                    ForEach(controller.options.rules) { Text($0.name).tag($0.id) }
                }
                Menu(ui.t("アプリを追加…")) {
                    ForEach(controller.appChoices) { app in
                        if let id = app.bundleID {
                            Button(app.name) { addApp(id: id, name: app.name) }
                        }
                    }
                    Divider()
                    Button(ui.t("ほかのアプリを選択…")) {
                        let picker = NSOpenPanel()
                        picker.allowedContentTypes = [.application]
                        picker.directoryURL = URL(fileURLWithPath: "/Applications")
                        if picker.runModal() == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier {
                            addApp(id: id, name: url.deletingPathExtension().lastPathComponent)
                        }
                    }
                }.fixedSize()
                Button(ui.t("標準に戻す")) {
                    controller.options.rules.removeAll { $0.id == controller.selectedRule }
                    controller.selectedRule = controller.options.rules.first?.id ?? ""
                }.disabled(controller.options.rules.isEmpty)
            }
            hint("録音を開始したアプリに合わせて切り替えます。登録のないアプリには標準の設定を使います。")
            if let rule = controller.options.rules.first(where: { $0.id == controller.selectedRule }) {
                profileEditor(Binding(get: {
                    controller.options.rules.first(where: { $0.id == rule.id })?.profile ?? rule.profile
                }, set: { value in
                    if let i = controller.options.rules.firstIndex(where: { $0.id == rule.id }) {
                        controller.options.rules[i].profile = value
                    }
                }), isDefault: false)
            }
        }
        .onAppear {
            controller.appChoices = AudioInventory.applications()
            if controller.selectedRule.isEmpty { controller.selectedRule = controller.options.rules.first?.id ?? "" }
        }
    }

    var technology: some View {
        let terms = DictationTerm.technology
        let visible = terms.filter {
            controller.termQuery.isEmpty || $0.written.localizedCaseInsensitiveContains(controller.termQuery) ||
                $0.reading.localizedCaseInsensitiveContains(controller.termQuery)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Toggle(ui.t("IT用語を音声入力に使う"), isOn: $controller.options.usesIT)
            hint("読みが近い単語を文脈に合わせて補正します。")
            HStack {
                TextField(ui.t("単語を検索"), text: $controller.termQuery).textFieldStyle(.roundedBorder)
                Text("\(visible.count) / \(terms.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            List(visible) { term in
                HStack {
                    Text(verbatim: term.written).fontWeight(.medium)
                    Spacer()
                    Text(verbatim: term.reading).foregroundStyle(.secondary)
                }
            }.frame(minHeight: 130, maxHeight: .infinity).listStyle(.inset)
        }
    }

    var learningView: some View {
        let items = controller.learning.items
        let pending = items.filter { !$0.active }
        let active = items.filter(\.active)
        return VStack(alignment: .leading, spacing: 10) {
            if controller.automatic { hint("日本語の音声入力が対象です。") }
            Toggle(ui.t("入力後の修正から学習"), isOn: $controller.preferences.corrections)
            hint("入力後45秒間、同じ入力欄で音声入力した部分だけを確認します。キー操作は記録しません。")
            Toggle(ui.t("明確な固有名詞の修正を自動登録"), isOn: $controller.preferences.automatic)
                .disabled(!controller.preferences.corrections).padding(.leading, 18)
            Divider()
            Toggle(ui.t("新しい履歴から定期的に候補を作成"), isOn: $controller.preferences.periodic)
                .disabled(!controller.options.historyEnabled)
            if !controller.options.historyEnabled { hint("自動解析には「履歴」で保存をオンにしてください。") }
            HStack {
                Button(ui.t("履歴から候補を作成")) { controller.analyzeHistory() }
                    .disabled(controller.analyzing || controller.busy || controller.history.entries.isEmpty)
                if controller.analyzing { ProgressView().controlSize(.small) }
                Text(controller.options.standard.editor.title).foregroundStyle(.secondary)
            }
            hint("履歴から固有名詞の候補を作成します。登録するまで置き換えません。")
            if let error = controller.learning.error {
                Text(ui.t(error)).foregroundStyle(.orange)
            } else if !controller.analysisNote.isEmpty { hint(controller.analysisNote) }
            List {
                if !pending.isEmpty {
                    Section(ui.t("確認待ち")) { ForEach(pending) { item in spelling(item) } }
                }
                if !active.isEmpty {
                    Section(ui.t("登録済み")) { ForEach(active) { item in spelling(item) } }
                }
            }.frame(minHeight: 130, maxHeight: .infinity).listStyle(.inset).buttonStyle(.borderless)
                .overlay { if items.isEmpty { hint("学習した単語はありません") } }
            HStack {
                Text("\(ui.t("確認待ち")) \(pending.count)   ·   \(ui.t("登録済み")) \(active.count)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(ui.t("学習内容をリセット…")) { controller.confirmingReset = true }
            }
        }.alert(ui.t("学習した単語と候補を削除し、学習をオフにしますか？"), isPresented: $controller.confirmingReset) {
            Button(ui.t("削除"), role: .destructive) { controller.resetLearning() }
            Button(ui.t("キャンセル"), role: .cancel) {}
        } message: { Text(ui.t("手動で登録した単語と入力履歴は残ります。")) }
    }

    private func readings(_ heard: String, id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: heard)
            let variants = controller.learning.variants(for: id)
            if !variants.isEmpty {
                Text(verbatim: variants.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func spelling(_ item: LearnedSpelling) -> some View {
        HStack {
            readings(item.heard, id: item.id)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(verbatim: item.written).frame(maxWidth: .infinity, alignment: .leading)
            Text(ui.t(item.fromCorrection ? "打ち直し" : "履歴")).font(.caption).foregroundStyle(.secondary)
            if !item.active {
                Button(ui.t("登録")) { controller.learning.approve(item.id, manual: controller.options.rules(for: .ja)) }
            }
            InlineAction(title: ui.t(item.active ? "削除" : "見送る"), symbol: item.active ? "trash" : "xmark") {
                controller.learning.remove(item)
            }
        }
    }


    var history: some View {
        let entries = controller.history.entries.filter {
            controller.search.isEmpty || $0.original.localizedCaseInsensitiveContains(controller.search)
                || $0.output.localizedCaseInsensitiveContains(controller.search)
                || $0.app.localizedCaseInsensitiveContains(controller.search)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Toggle(ui.t("音声入力の履歴をこのMacに保存"), isOn: $controller.options.historyEnabled)
            hint("認識文と入力結果を最新100件まで保存します。録音は保存しません。オフにしても既存の履歴は残ります。")
            if let error = controller.history.error { Text(ui.t(error)).foregroundStyle(.orange) }
            HStack {
                TextField(ui.t("履歴を検索"), text: $controller.search).textFieldStyle(.roundedBorder)
                Button(ui.t("すべて削除…")) { controller.confirmingClear = true }
                    .disabled(controller.history.entries.isEmpty && controller.history.error == nil)
            }
            List(entries) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(entry.date, format: .dateTime.month().day().hour().minute())
                        Text(entry.app)
                        Text((SpeechLanguage(rawValue: entry.language).map(ui.languageName) ?? entry.language)
                             + (entry.destination.flatMap(SpeechLanguage.init(rawValue:)).map { " → " + ui.languageName($0) } ?? ""))
                        if !entry.inserted { Text(ui.t("入力未確認")).foregroundStyle(.orange) }
                        Spacer()
                        CopyTextButton(text: entry.output, title: ui.t("コピー"), confirmation: ui.t("コピーしました"))
                        InlineAction(title: ui.t("削除"), symbol: "trash") {
                            controller.history.remove(entry.id)
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: entry.output).textSelection(.enabled)
                    if entry.original != entry.output {
                        DisclosureGroup(ui.t("認識文")) {
                            HStack(alignment: .top) {
                                Text(verbatim: entry.original).textSelection(.enabled)
                                Spacer(minLength: 4)
                                CopyTextButton(text: entry.original, title: ui.t("原文をコピー"), confirmation: ui.t("コピーしました"))
                            }
                        }
                    }
                }.padding(.vertical, 6)
            }.frame(minHeight: 130, maxHeight: .infinity).listStyle(.inset).buttonStyle(.borderless)
                .overlay { if entries.isEmpty { hint("該当する履歴はありません") } }
        }
        .alert(ui.t("音声入力の履歴をすべて削除しますか？"), isPresented: $controller.confirmingClear) {
            Button(ui.t("削除"), role: .destructive) { controller.history.clear() }
            Button(ui.t("キャンセル"), role: .cancel) {}
        }
    }
}


// This view checks permission on appearance, but reads the display only on an explicit test.
private struct ScreenAccess: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var controller: DictationController
    private final class Status: ObservableObject {
        @Published var allowed = CGPreflightScreenCaptureAccess()
        @Published var checking = false
        @Published var result: String?
        @Published var showHelp = false
    }
    @StateObject private var status = Status()

    private func refresh() {
        let current = CGPreflightScreenCaptureAccess()
        if current != status.allowed {
            status.allowed = current
            status.result = nil
            status.showHelp = false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ui.t("録音開始時に入力先の画面を一度だけ読み取り、関連する文字を整形に使います。画像と参照文は保存しません。"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Label(ui.t(status.allowed ? "画面収録を許可済み" : "画面収録の許可を確認できません"),
                      systemImage: status.allowed ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(status.allowed ? Color.secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if status.allowed {
                    Button(ui.t("読み取りをテスト")) {
                        status.result = nil
                        status.checking = true
                    }
                    .disabled(status.checking || controller.busy)
                    .help(ui.t("設定ウインドウのある画面を一度だけ読み取ります。"))
                    if status.checking { ProgressView().controlSize(.small).accessibilityLabel(ui.t("確認中…")) }
                } else {
                    Button(ui.t("画面収録を設定…")) {
                        controller.setupScreenCapture()
                        refresh()
                    }
                }
            }
            if let result = status.result {
                Text(ui.t(result)).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if !status.allowed {
                DisclosureGroup(ui.t("すでに許可している場合"), isExpanded: $status.showHelp) {
                    Text(ui.t("アプリを終了し、開き直してください。改善しない場合は、システム設定の「画面収録とシステムオーディオ録音」でfathertongueを一覧から削除し、アプリケーションフォルダから追加し直してください。"))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .task(id: status.checking) {
            guard status.checking else { return }
            defer { status.checking = false }
            refresh()
            guard status.allowed else { return }
            let screen = NSApp.keyWindow?.screen ?? NSScreen.main
            let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
            let text = await ScreenContext.read(displayID: id, language: controller.source)
            guard !Task.isCancelled else { return }
            refresh()
            guard status.allowed else { return }
            if let text {
                status.result = text.isEmpty ? "画面に文字が見つかりませんでした。" : "画面の文字を読み取れました。"
            } else {
                status.result = "画面を読み取れませんでした。アプリを開き直して再度お試しください。"
            }
        }
    }
}
